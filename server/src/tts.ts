import { randomUUID } from 'node:crypto';

export interface TtsClient {
  synthesize(text: string): Promise<Buffer>;
}

export interface VolcTtsOptions {
  appId: string;
  accessToken: string;
  cluster: string;
  voiceId: string;
  endpoint: string;
}

export class VolcTtsClient implements TtsClient {
  constructor(
    private readonly options: VolcTtsOptions,
    private readonly fetchImpl: typeof fetch = fetch,
    private readonly timeoutMs = 15_000,
  ) {}

  async synthesize(text: string): Promise<Buffer> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    try {
      const response = await this.fetchImpl(this.options.endpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer;${this.options.accessToken}`,
        },
        body: JSON.stringify({
          app: {
            appid: this.options.appId,
            token: this.options.accessToken,
            cluster: this.options.cluster,
          },
          user: { uid: 'zhibo-platform-local' },
          audio: {
            voice_type: this.options.voiceId,
            encoding: 'mp3',
            speed_ratio: 1,
            volume_ratio: 1,
            pitch_ratio: 1,
          },
          request: {
            reqid: randomUUID(),
            text,
            text_type: 'plain',
            operation: 'query',
          },
        }),
        signal: controller.signal,
      });
      if (!response.ok) {
        throw new Error(`TTS 服务请求失败（HTTP ${response.status}）`);
      }
      const payload = await response.json() as { code?: unknown; data?: unknown };
      if (payload.code !== 3000 || typeof payload.data !== 'string' || !payload.data) {
        throw new Error('TTS 服务返回错误或空音频');
      }
      const base64 = payload.data.replace(/\s/g, '');
      if (!/^[A-Za-z0-9+/]*={0,2}$/.test(base64)) {
        throw new Error('TTS 服务返回了无效音频');
      }
      const audio = Buffer.from(base64, 'base64');
      if (audio.length === 0) throw new Error('TTS 服务返回了空音频');
      return audio;
    } catch (error) {
      if (error instanceof Error && error.message.startsWith('TTS 服务')) throw error;
      throw new Error('TTS 服务请求失败或超时');
    } finally {
      clearTimeout(timer);
    }
  }
}
