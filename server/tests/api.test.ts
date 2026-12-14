import { afterEach, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../src/app.js';
import { createTestConfig, FakeAi, FakeTts } from './helpers.js';

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function makeApp(options: { apiToken?: string; tts?: FakeTts } = {}) {
  const app = await buildApp({
    config: createTestConfig({ apiToken: options.apiToken ?? 'test-token' }),
    ai: new FakeAi(),
    tts: options.tts,
  });
  apps.push(app);
  return app;
}

describe('API', () => {
  it('除健康和本地音频外校验 Bearer Token', async () => {
    const app = await makeApp();
    expect((await app.inject({ method: 'GET', url: '/health' })).statusCode).toBe(200);
    const health = await app.inject({ method: 'GET', url: '/health' });
    expect(Number.isSafeInteger(health.json().timestamp)).toBe(true);
    expect((await app.inject({ method: 'GET', url: '/api/products' })).statusCode).toBe(401);
    expect((await app.inject({
      method: 'GET',
      url: '/api/products',
      headers: { authorization: 'Bearer wrong' },
    })).statusCode).toBe(401);
    expect((await app.inject({
      method: 'GET',
      url: '/api/products',
      headers: { authorization: 'Bearer test-token' },
    })).statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: '/audio/not-found.mp3' })).statusCode).toBe(404);
  });

  it('模拟评论接口强制 simulated=true', async () => {
    const app = await makeApp();
    const response = await app.inject({
      method: 'POST',
      url: '/api/simulator/comments',
      headers: { authorization: 'Bearer test-token' },
      payload: {
        platform: 'douyin',
        roomId: 'room-1',
        userId: 'user-1',
        nickname: '测试用户',
        content: '请介绍商品',
        simulated: false,
      },
    });
    expect(response.statusCode).toBe(400);
    expect(response.json().error.message).toContain('simulated=true');
  });

  it('平台连接状态真实反映配置，未配置回复返回 503 未接入', async () => {
    const app = await makeApp();
    const statusResponse = await app.inject({
      method: 'GET',
      url: '/api/platforms',
      headers: { authorization: 'Bearer test-token' },
    });
    const platforms = statusResponse.json();
    expect(platforms.find((item: any) => item.platform === 'custom').comments).toBe('unsupported');
    expect(platforms.every((item: any) => item.comments !== 'connected')).toBe(true);
    expect(platforms.every((item: any) => item.reply === 'not_configured')).toBe(true);

    const response = await app.inject({
      method: 'POST',
      url: '/api/platforms/douyin/replies',
      headers: { authorization: 'Bearer test-token' },
      payload: { roomId: 'room-1', userId: 'user-1', text: '测试回复' },
    });
    expect(response.statusCode).toBe(503);
    expect(response.json().error.message).toContain('未接入');
  });

  it('TTS 配置后可返回音频字节', async () => {
    const app = await makeApp({ tts: new FakeTts() });
    const response = await app.inject({
      method: 'POST',
      url: '/api/tts',
      headers: { authorization: 'Bearer test-token' },
      payload: { text: '你好，欢迎来到直播间' },
    });
    expect(response.statusCode).toBe(200);
    expect(response.headers['content-type']).toContain('audio/mpeg');
    expect(response.rawPayload).toEqual(Buffer.from('fake-mp3-audio'));
    expect(response.headers['x-audio-url']).toMatch(/^\/audio\/.+\.mp3$/);
    expect(response.headers['x-audio-expires-at']).toMatch(/^\d+$/);
  });

  it('TTS 未配置返回 503', async () => {
    const app = await makeApp();
    const response = await app.inject({
      method: 'POST',
      url: '/api/tts',
      headers: { authorization: 'Bearer test-token' },
      payload: { text: '你好' },
    });
    expect(response.statusCode).toBe(503);
    expect(response.json().error.message).toContain('未配置');
  });

  it('接受固定 iOS 模拟请求并输出完整 Unix 毫秒契约', async () => {
    const app = await makeApp();
    const productResponse = await app.inject({
      method: 'POST',
      url: '/api/products',
      headers: { authorization: 'Bearer test-token' },
      payload: {
        name: '测试商品',
        category: '测试',
        description: '商品事实',
        sellingPoints: ['可靠'],
        price: 39.9,
        serviceArea: '全国',
        disclaimers: [],
        enabled: true,
      },
    });
    expect(productResponse.statusCode).toBe(201);
    expect(Number.isSafeInteger(productResponse.json().createdAt)).toBe(true);
    expect(Number.isSafeInteger(productResponse.json().updatedAt)).toBe(true);

    await app.inject({
      method: 'PUT',
      url: '/api/automation/settings',
      headers: { authorization: 'Bearer test-token' },
      payload: {
        enabled: true,
        autoTextReply: true,
        semanticEnabled: true,
        roomCooldownSeconds: 0,
        userCooldownSeconds: 0,
      },
    });
    const timestamp = 1_767_225_600_000;
    const response = await app.inject({
      method: 'POST',
      url: '/api/simulator/comments',
      headers: { authorization: 'Bearer test-token' },
      payload: {
        platform: 'custom',
        roomId: 'simulator',
        userId: 'ios-simulator',
        nickname: '本机模拟',
        content: '请介绍商品',
        timestamp,
        simulated: true,
      },
    });

    expect(response.statusCode).toBe(201);
    const result = response.json();
    expect(result.comment).toMatchObject({
      platform: 'custom',
      roomId: 'simulator',
      userId: 'ios-simulator',
      nickname: '本机模拟',
      content: '请介绍商品',
      timestamp,
      simulated: true,
      blocked: false,
      blockedReason: null,
    });
    expect(Object.keys(result.comment).sort()).toEqual([
      'blocked', 'blockedReason', 'content', 'id', 'nickname', 'platform',
      'roomId', 'simulated', 'timestamp', 'userId',
    ]);
    expect(Number.isSafeInteger(result.comment.timestamp)).toBe(true);
    expect(Object.keys(result.reply).sort()).toEqual([
      'audioUrl', 'commentId', 'createdAt', 'id', 'platform', 'reason', 'roomId',
      'simulated', 'source', 'status', 'text', 'ttsStatus', 'userId',
    ]);
    expect(result.reply).toMatchObject({
      commentId: result.comment.id,
      platform: 'custom',
      roomId: 'simulator',
      userId: 'ios-simulator',
      source: 'automatic',
      status: 'queued',
      ttsStatus: 'not_requested',
      audioUrl: null,
      simulated: true,
    });
    expect(Number.isSafeInteger(result.reply.createdAt)).toBe(true);

    const comments = await app.inject({
      method: 'GET', url: '/api/comments', headers: { authorization: 'Bearer test-token' },
    });
    expect(comments.json()[0].timestamp).toBe(timestamp);
    const replies = await app.inject({
      method: 'GET', url: '/api/replies', headers: { authorization: 'Bearer test-token' },
    });
    expect(replies.json()[0]).toEqual(result.reply);
  });

  it('拒绝非整数或超出合理范围的模拟时间戳', async () => {
    const app = await makeApp();
    for (const timestamp of [-1, 1.5, '1767225600000', 4_102_444_800_001]) {
      const response = await app.inject({
        method: 'POST',
        url: '/api/simulator/comments',
        headers: { authorization: 'Bearer test-token' },
        payload: {
          platform: 'custom',
          roomId: 'simulator',
          userId: 'ios-simulator',
          nickname: '本机模拟',
          content: '测试',
          timestamp,
          simulated: true,
        },
      });
      expect(response.statusCode).toBe(400);
    }
  });
});
