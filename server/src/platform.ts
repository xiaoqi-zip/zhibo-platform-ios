import type { PlatformReplyConfig } from './config.js';
import type { Platform } from './types.js';

export interface PlatformSendInput {
  roomId: string;
  userId: string;
  text: string;
  commentId: string | null;
}

export interface PlatformSender {
  send(platform: Platform, input: PlatformSendInput): Promise<void>;
}

export function isPlatformReplyConfigured(
  configs: Record<Platform, PlatformReplyConfig>,
  platform: Platform,
): boolean {
  const config = configs[platform];
  return Boolean(config.endpoint && config.token);
}

export class HttpPlatformSender implements PlatformSender {
  constructor(
    private readonly configs: Record<Platform, PlatformReplyConfig>,
    private readonly fetchImpl: typeof fetch = fetch,
    private readonly timeoutMs = 10_000,
  ) {}

  async send(platform: Platform, input: PlatformSendInput): Promise<void> {
    const config = this.configs[platform];
    if (!isPlatformReplyConfigured(this.configs, platform)) {
      throw new Error('该平台回复通道未接入');
    }
    let endpoint: URL;
    try {
      endpoint = new URL(config.endpoint);
      if (endpoint.protocol !== 'http:' && endpoint.protocol !== 'https:') throw new Error();
    } catch {
      throw new Error('平台回复地址无效');
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    try {
      const response = await this.fetchImpl(endpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${config.token}`,
        },
        body: JSON.stringify(input),
        signal: controller.signal,
      });
      if (!response.ok) throw new Error(`平台回复发送失败（HTTP ${response.status}）`);
    } catch (error) {
      if (error instanceof Error && /^平台回复(发送失败|地址无效)/.test(error.message)) throw error;
      throw new Error('平台回复发送失败或超时');
    } finally {
      clearTimeout(timer);
    }
  }
}
