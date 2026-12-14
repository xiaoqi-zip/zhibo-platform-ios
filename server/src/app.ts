import { timingSafeEqual } from 'node:crypto';
import Fastify from 'fastify';
import type { FastifyInstance } from 'fastify';
import websocketPlugin from '@fastify/websocket';
import { loadConfig } from './config.js';
import type { AppConfig } from './config.js';
import { createDatabase } from './db.js';
import { AppError } from './errors.js';
import { OpenAiCompatibleAi } from './ai.js';
import type { AiGenerator } from './ai.js';
import { AudioStore } from './audio.js';
import { WebSocketEventPublisher } from './events.js';
import type { EventPublisher } from './events.js';
import { HttpPlatformSender, isPlatformReplyConfigured } from './platform.js';
import type { PlatformSender } from './platform.js';
import {
  CommentRepository,
  ProductRepository,
  ReplyRepository,
  SettingsRepository,
} from './repositories.js';
import { VolcTtsClient } from './tts.js';
import type { TtsClient } from './tts.js';
import { AutomationService } from './automation.js';
import { AccountStore } from './accounts.js';
import { AdminStore, registerAdminRoutes } from './admin.js';
import { LicenseStore } from './licensing.js';
import { notifyNewDevice } from './notifier.js';
import { registerMobileAuthRoutes } from './mobile-auth.js';
import { PLATFORMS } from './types.js';
import {
  parseLimit,
  parsePlatformReply,
  parseProductInput,
  parseProductUpdate,
  parseSettingsUpdate,
  parseSimulatorComment,
  parseTtsRequest,
  platformParam,
} from './validation.js';

export interface BuildAppOptions {
  config?: AppConfig;
  logger?: boolean;
  ai?: AiGenerator;
  tts?: TtsClient;
  platformSender?: PlatformSender;
  events?: EventPublisher;
  audioStore?: AudioStore;
}

function validToken(provided: string | undefined, expected: string): boolean {
  if (!provided) return false;
  const actualBuffer = Buffer.from(provided);
  const expectedBuffer = Buffer.from(`Bearer ${expected}`);
  return actualBuffer.length === expectedBuffer.length && timingSafeEqual(actualBuffer, expectedBuffer);
}

export async function buildApp(options: BuildAppOptions = {}): Promise<FastifyInstance> {
  const startedAt = Date.now();
  const config = options.config || loadConfig();
  const app = Fastify({ logger: options.logger ?? false });
  const db = createDatabase(config.databasePath);
  const products = new ProductRepository(db);
  const comments = new CommentRepository(db);
  const replies = new ReplyRepository(db);
  const settings = new SettingsRepository(db);
  const licensing = new LicenseStore(db, { masterKey: config.masterKey, publicUrl: config.publicUrl }, {
    onNewDevice: notifyNewDevice,
  });
  const accounts = new AccountStore(db, config.smsProvider);
  const admin = new AdminStore(db);
  const webSocketEvents = new WebSocketEventPublisher();
  const events = options.events || webSocketEvents;
  const audioStore = options.audioStore || new AudioStore(config.audioDir);
  const platformSender = options.platformSender || new HttpPlatformSender(config.platformReplies);
  const ai = options.ai || (config.aiApiKey
    ? new OpenAiCompatibleAi({
        baseUrl: config.aiBaseUrl,
        apiKey: config.aiApiKey,
        model: config.aiModel,
      })
    : undefined);
  const ttsConfigured = Boolean(
    config.volcAppId && config.volcAccessToken && config.volcCluster && config.volcVoiceId,
  );
  const tts = options.tts || (ttsConfigured
    ? new VolcTtsClient({
        appId: config.volcAppId,
        accessToken: config.volcAccessToken,
        cluster: config.volcCluster,
        voiceId: config.volcVoiceId,
        endpoint: config.volcTtsEndpoint,
      })
    : undefined);
  const automation = new AutomationService({
    comments,
    replies,
    settings,
    products,
    events,
    audioStore,
    ai,
    tts,
    platformSender,
  });

  await app.register(websocketPlugin);

  app.addHook('onRequest', async (request, reply) => {
    const pathname = new URL(request.url, 'http://localhost').pathname;
    if (!config.apiToken || pathname === '/health' || pathname.startsWith('/audio/')) return;
    // 后台页面与接口自带本机限制 + 后台令牌校验；App 端授权/账号接口面向终端用户，不暴露服务端 API_TOKEN
    if (
      pathname.startsWith('/admin')
      || pathname.startsWith('/api/admin')
      || pathname.startsWith('/api/license/')
      || pathname.startsWith('/api/auth/')
    ) return;
    if (!validToken(request.headers.authorization, config.apiToken)) {
      await reply
        .code(401)
        .header('WWW-Authenticate', 'Bearer')
        .send({ error: { code: 'UNAUTHORIZED', message: '需要有效的 Bearer Token' } });
    }
  });

  app.addHook('onClose', async () => {
    db.close();
  });

  app.setNotFoundHandler((_request, reply) => {
    reply.code(404).send({ error: { code: 'NOT_FOUND', message: '请求的接口不存在' } });
  });

  app.setErrorHandler((error, request, reply) => {
    if (error instanceof AppError) {
      reply.code(error.statusCode).send({ error: { code: error.code, message: error.message } });
      return;
    }
    if ((error as { statusCode?: number }).statusCode === 400) {
      reply.code(400).send({ error: { code: 'BAD_REQUEST', message: '请求格式错误或 JSON 无效' } });
      return;
    }
    request.log.error({ err: error }, '未处理的请求错误');
    reply.code(500).send({ error: { code: 'INTERNAL_ERROR', message: '服务器内部错误' } });
  });

  app.get('/health', async () => ({ status: 'ok', service: 'qixi-zhibo', timestamp: Date.now() }));

  app.get('/api/products', async () => products.list());
  app.post('/api/products', async (request, reply) => {
    const product = products.create(parseProductInput(request.body));
    reply.code(201).send(product);
  });
  app.put('/api/products/:id', async (request) => {
    const { id } = request.params as { id: string };
    const product = products.update(id, parseProductUpdate(request.body));
    if (!product) throw new AppError(404, 'PRODUCT_NOT_FOUND', '产品不存在');
    return product;
  });
  app.delete('/api/products/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    if (!products.delete(id)) throw new AppError(404, 'PRODUCT_NOT_FOUND', '产品不存在');
    reply.code(204).send();
  });

  app.get('/api/comments', async (request) => {
    const query = request.query as { limit?: unknown; roomId?: unknown };
    if (query.roomId !== undefined && (typeof query.roomId !== 'string' || query.roomId.length > 100)) {
      throw new AppError(400, 'INVALID_REQUEST', 'roomId 查询参数无效');
    }
    return comments.list(parseLimit(query.limit), query.roomId as string | undefined);
  });
  app.post('/api/simulator/comments', async (request, reply) => {
    const result = await automation.ingest(parseSimulatorComment(request.body));
    reply.code(201).send(result);
  });
  app.post('/api/comments/:id/retry', async (request) => {
    const { id } = request.params as { id: string };
    const comment = comments.getById(id);
    if (!comment) throw new AppError(404, 'COMMENT_NOT_FOUND', '评论不存在');
    return automation.process(comment, 'retry');
  });

  app.get('/api/automation/settings', async () => settings.get());
  app.put('/api/automation/settings', async (request) => {
    const update = parseSettingsUpdate(request.body);
    if (update.selectedProductId && !products.getById(update.selectedProductId)) {
      throw new AppError(400, 'INVALID_PRODUCT', 'selectedProductId 对应的产品不存在');
    }
    const merged = { ...settings.get(), ...update };
    if (merged.minReplyLength > merged.maxReplyLength) {
      throw new AppError(400, 'INVALID_LENGTH_RANGE', 'minReplyLength 不能大于 maxReplyLength');
    }
    return settings.update(update);
  });

  app.get('/api/replies', async (request) => {
    const query = request.query as { limit?: unknown; commentId?: unknown };
    if (query.commentId !== undefined && (typeof query.commentId !== 'string' || query.commentId.length > 100)) {
      throw new AppError(400, 'INVALID_REQUEST', 'commentId 查询参数无效');
    }
    return replies.list(parseLimit(query.limit), query.commentId as string | undefined);
  });

  app.get('/api/platforms', async () => PLATFORMS.map((platform) => ({
    platform,
    comments: platform === 'custom' ? 'unsupported' : 'not_connected',
    reply: isPlatformReplyConfigured(config.platformReplies, platform) ? 'configured' : 'not_configured',
  })));

  app.post('/api/platforms/:platform/replies', async (request) => {
    const platform = platformParam((request.params as { platform: unknown }).platform);
    const input = parsePlatformReply(request.body);
    let simulated = false;
    if (input.commentId) {
      const comment = comments.getById(input.commentId);
      if (!comment) throw new AppError(404, 'COMMENT_NOT_FOUND', '评论不存在');
      if (comment.simulated) {
        throw new AppError(400, 'SIMULATED_PLATFORM_SEND', '模拟评论不能发送到真实平台');
      }
      if (comment.platform !== platform) {
        throw new AppError(400, 'PLATFORM_MISMATCH', '评论平台与请求平台不一致');
      }
      input.roomId = comment.roomId;
      input.userId = comment.userId;
      simulated = comment.simulated;
    }
    if (!isPlatformReplyConfigured(config.platformReplies, platform)) {
      throw new AppError(503, 'PLATFORM_NOT_CONNECTED', `${platform} 平台回复未接入，请配置对应 endpoint 和 token`);
    }
    let log = replies.create({
      commentId: input.commentId || null,
      platform,
      roomId: input.roomId,
      userId: input.userId,
      source: 'manual',
      text: input.text,
      status: 'queued',
      reason: null,
      ttsStatus: 'not_requested',
      audioUrl: null,
      simulated,
    });
    events.publish('reply', log);
    try {
      await platformSender.send(platform, {
        roomId: input.roomId,
        userId: input.userId,
        text: input.text,
        commentId: input.commentId || null,
      });
    } catch (error) {
      log = replies.update(log.id, {
        status: 'failed',
        reason: error instanceof Error ? error.message.slice(0, 200) : '平台回复发送失败',
      })!;
      events.publish('reply', log);
      throw new AppError(502, 'PLATFORM_SEND_FAILED', '平台回复发送失败，详情已记录到回复日志');
    }
    log = replies.update(log.id, { status: 'sent' })!;
    events.publish('reply', log);
    return log;
  });

  app.post('/api/tts', async (request, reply) => {
    const text = parseTtsRequest(request.body);
    if (!tts) throw new AppError(503, 'TTS_NOT_CONFIGURED', '火山 TTS 未配置');
    let audio: Buffer;
    try {
      audio = await tts.synthesize(text);
    } catch {
      throw new AppError(502, 'TTS_FAILED', 'TTS 合成失败，请检查服务配置或稍后重试');
    }
    const saved = await audioStore.save(audio);
    reply
      .type('audio/mpeg')
      .header('Cache-Control', 'no-store')
      .header('X-Audio-URL', saved.url)
      .header('X-Audio-Expires-At', saved.expiresAt)
      .send(audio);
  });

  app.get('/audio/:file', async (request, reply) => {
    const { file } = request.params as { file: string };
    const audio = await audioStore.read(file);
    if (!audio) throw new AppError(404, 'AUDIO_NOT_FOUND', '音频不存在或已过期');
    reply.type('audio/mpeg').header('Cache-Control', 'private, max-age=60').send(audio);
  });

  app.get('/ws', { websocket: true }, (socket) => {
    webSocketEvents.add(socket);
    socket.on('close', () => webSocketEvents.remove(socket));
    socket.on('error', () => webSocketEvents.remove(socket));
  });

  registerMobileAuthRoutes(app, { licensing, accounts });
  registerAdminRoutes(app, { config, admin, licensing, accounts, startedAt });

  return app;
}
