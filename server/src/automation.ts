import type { AudioStore } from './audio.js';
import type { AiGenerator } from './ai.js';
import type { EventPublisher } from './events.js';
import type { PlatformSender } from './platform.js';
import type {
  CommentRepository,
  ProductRepository,
  ReplyRepository,
  SettingsRepository,
} from './repositories.js';
import type { TtsClient } from './tts.js';
import type {
  Comment,
  CommentInput,
  ProcessingResult,
  Product,
  ReplyLog,
  ReplyLogInput,
  ReplySource,
} from './types.js';

interface AutomationDependencies {
  comments: CommentRepository;
  replies: ReplyRepository;
  settings: SettingsRepository;
  products: ProductRepository;
  events: EventPublisher;
  audioStore: AudioStore;
  now?: () => number;
  ai?: AiGenerator;
  tts?: TtsClient;
  platformSender?: PlatformSender;
}

function matchedWord(content: string, words: string[]): string | null {
  const normalized = content.toLocaleLowerCase();
  return words.find((word) => word && normalized.includes(word.toLocaleLowerCase())) || null;
}

function cleanReplyText(text: string, maxLength: number): string {
  const plain = text
    .replace(/[\u0000-\u001f\u007f]/g, ' ')
    .replace(/[`*_#>\[\]]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  return Array.from(plain).slice(0, maxLength).join('');
}

function keywordReply(comment: string, product: Product): string | null {
  if (/价格|多少钱|怎么卖/.test(comment)) {
    return `${product.name}的价格是 ${product.price} 元。`;
  }
  if (/服务范围|服务区域|配送范围|哪里可以送/.test(comment)) {
    return `${product.name}的服务范围：${product.serviceArea}`;
  }
  return null;
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message.slice(0, 200) : '未知错误';
}

export class AutomationService {
  private readonly now: () => number;

  constructor(private readonly deps: AutomationDependencies) {
    this.now = deps.now || Date.now;
  }

  async ingest(input: CommentInput): Promise<ProcessingResult> {
    const comment = this.deps.comments.create(input);
    this.deps.events.publish('comment', comment);
    return this.process(comment, 'automatic');
  }

  async process(comment: Comment, source: ReplySource = 'automatic'): Promise<ProcessingResult> {
    const settings = this.deps.settings.get();
    const incomingWord = comment.blocked
      ? null
      : matchedWord(comment.content, settings.blockedWords);
    if (incomingWord) {
      comment = this.deps.comments.markBlocked(comment.id, `命中屏蔽词：${incomingWord}`)!;
      this.deps.events.publish('comment', comment);
    }
    if (comment.blocked) {
      return this.result(comment, source, {
        text: '',
        status: 'skipped',
        reason: comment.blockedReason || '评论已被屏蔽',
      });
    }

    if (/投诉|转人工|找人工|要人工|人工客服|真人客服/.test(comment.content)) {
      return this.result(comment, source, {
        text: '',
        status: 'skipped',
        reason: '投诉或人工请求，已跳过自动回复并等待人工处理',
      });
    }

    if (!settings.enabled || !settings.autoTextReply) {
      return this.result(comment, source, {
        text: '',
        status: 'skipped',
        reason: '自动文字回复未开启',
      });
    }

    const currentTime = this.now();
    if (settings.roomCooldownSeconds > 0) {
      const since = currentTime - settings.roomCooldownSeconds * 1000;
      if (this.deps.replies.hasRecentRoomReply(comment.platform, comment.roomId, since)) {
        return this.result(comment, source, {
          text: '',
          status: 'skipped',
          reason: `房间冷却中（${settings.roomCooldownSeconds} 秒）`,
        });
      }
    }
    if (settings.userCooldownSeconds > 0) {
      const since = currentTime - settings.userCooldownSeconds * 1000;
      if (this.deps.replies.hasRecentUserReply(comment.platform, comment.roomId, comment.userId, since)) {
        return this.result(comment, source, {
          text: '',
          status: 'skipped',
          reason: `用户冷却中（${settings.userCooldownSeconds} 秒）`,
        });
      }
    }
    const hourAgo = currentTime - 60 * 60 * 1000;
    if (this.deps.replies.countGeneratedSince(hourAgo) >= settings.hourlyReplyLimit) {
      return this.result(comment, source, {
        text: '',
        status: 'skipped',
        reason: `已达到每小时 ${settings.hourlyReplyLimit} 条回复上限`,
      });
    }

    const selected = settings.selectedProductId
      ? this.deps.products.getById(settings.selectedProductId)
      : null;
    const products = settings.selectedProductId
      ? (selected?.enabled ? [selected] : [])
      : this.deps.products.listEnabled();
    if (products.length === 0) {
      return this.result(comment, source, {
        text: '',
        status: 'skipped',
        reason: '未配置可用的产品资料',
      });
    }

    let generated: string | null = keywordReply(comment.content, products[0]!);
    try {
      if (!generated && settings.semanticEnabled && this.deps.ai) {
        generated = await this.deps.ai.generate({
          comment: comment.content,
          products,
          maxReplyLength: settings.maxReplyLength,
        });
      }
    } catch (error) {
      return this.result(comment, source, {
        text: '',
        status: 'failed',
        reason: `AI 生成失败：${errorMessage(error)}`,
      });
    }
    if (!generated) {
      return this.result(comment, source, {
        text: '',
        status: 'skipped',
        reason: settings.semanticEnabled ? 'AI 服务未配置，无法生成回复' : '未命中关键词且语义回复未开启',
      });
    }

    const text = cleanReplyText(generated, settings.maxReplyLength);
    if (Array.from(text).length < settings.minReplyLength) {
      return this.result(comment, source, {
        text,
        status: 'failed',
        reason: `生成回复长度不足 ${settings.minReplyLength} 个字符`,
      });
    }
    const sensitiveWord = matchedWord(text, settings.sensitiveWords);
    if (sensitiveWord) {
      return this.result(comment, source, {
        text,
        status: 'blocked',
        reason: `输出命中敏感词：${sensitiveWord}`,
      });
    }

    let reply = this.record(comment, source, {
      text,
      status: 'queued',
      reason: comment.simulated ? '模拟回复仅生成文本与语音，不发送平台' : null,
      ttsStatus: 'not_requested',
      audioUrl: null,
    });

    if (settings.autoTTS) {
      if (!this.deps.tts) {
        reply = this.updateReply(reply, {
          ttsStatus: 'failed',
          reason: '文本已生成，但火山 TTS 未配置',
        });
        this.publishTts(reply, 'failed', null);
      } else {
        try {
          const audio = await this.deps.tts.synthesize(text);
          const saved = await this.deps.audioStore.save(audio);
          reply = this.updateReply(reply, { ttsStatus: 'success', audioUrl: saved.url });
          this.publishTts(reply, 'success', saved.url);
        } catch (error) {
          reply = this.updateReply(reply, {
            ttsStatus: 'failed',
            reason: `TTS 合成失败：${errorMessage(error)}`,
          });
          this.publishTts(reply, 'failed', null);
        }
      }
    }

    if (!comment.simulated && this.deps.platformSender && reply.status === 'queued') {
      try {
        await this.deps.platformSender.send(comment.platform, {
          roomId: comment.roomId,
          userId: comment.userId,
          text,
          commentId: comment.id,
        });
        reply = this.updateReply(reply, { status: 'sent', reason: null });
      } catch (error) {
        reply = this.updateReply(reply, {
          status: 'failed',
          reason: `平台发送失败：${errorMessage(error)}`,
        });
      }
    }
    return { comment, reply };
  }

  private result(
    comment: Comment,
    source: ReplySource,
    input: Pick<ReplyLogInput, 'text' | 'status' | 'reason'>,
  ): ProcessingResult {
    return { comment, reply: this.record(comment, source, input) };
  }

  private record(
    comment: Comment,
    source: ReplySource,
    input: Pick<ReplyLogInput, 'text' | 'status' | 'reason'> & Partial<ReplyLogInput>,
  ): ReplyLog {
    const reply = this.deps.replies.create({
      commentId: comment.id,
      platform: comment.platform,
      roomId: comment.roomId,
      userId: comment.userId,
      source,
      text: input.text,
      status: input.status,
      reason: input.reason,
      ttsStatus: input.ttsStatus || 'not_requested',
      audioUrl: input.audioUrl || null,
      simulated: comment.simulated,
    });
    this.deps.events.publish('reply', reply);
    return reply;
  }

  private updateReply(reply: ReplyLog, update: Parameters<ReplyRepository['update']>[1]): ReplyLog {
    const updated = this.deps.replies.update(reply.id, update)!;
    this.deps.events.publish('reply', updated);
    return updated;
  }

  private publishTts(reply: ReplyLog, status: 'success' | 'failed', audioUrl: string | null): void {
    this.deps.events.publish('tts', {
      replyId: reply.id,
      commentId: reply.commentId,
      status,
      audioUrl,
      simulated: reply.simulated,
    });
  }
}
