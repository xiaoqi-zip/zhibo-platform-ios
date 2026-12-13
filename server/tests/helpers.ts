import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { AppConfig } from '../src/config.js';
import type { AiGenerator, AiGenerateInput } from '../src/ai.js';
import type { TtsClient } from '../src/tts.js';
import type { PlatformSender, PlatformSendInput } from '../src/platform.js';
import type { EventPublisher } from '../src/events.js';

export function createTestConfig(overrides: Partial<AppConfig> = {}): AppConfig {
  return {
    port: 8787,
    host: '127.0.0.1',
    databasePath: ':memory:',
    audioDir: mkdtempSync(join(tmpdir(), 'zhibo-audio-')),
    apiToken: 'test-token',
    aiBaseUrl: 'https://api.deepseek.com/v1',
    aiApiKey: 'test-ai-key',
    aiModel: 'deepseek-chat',
    volcAppId: '',
    volcAccessToken: '',
    volcCluster: '',
    volcVoiceId: '',
    volcTtsEndpoint: 'https://openspeech.bytedance.com/api/v1/tts',
    platformReplies: {
      custom: { endpoint: '', token: '' },
      douyin: { endpoint: '', token: '' },
      kuaishou: { endpoint: '', token: '' },
      wechat: { endpoint: '', token: '' },
      bilibili: { endpoint: '', token: '' },
    },
    adminPassword: '',
    adminLocalOnly: true,
    smsProvider: 'dev',
    masterKey: 'awa520ill',
    publicUrl: '',
    ...overrides,
  };
}

export class FakeAi implements AiGenerator {
  calls: AiGenerateInput[] = [];
  reply = '这是一段合适的商品回复。';

  async generate(input: AiGenerateInput): Promise<string> {
    this.calls.push(input);
    return this.reply;
  }
}

export class FakeTts implements TtsClient {
  calls: string[] = [];
  audio = Buffer.from('fake-mp3-audio');

  async synthesize(text: string): Promise<Buffer> {
    this.calls.push(text);
    return this.audio;
  }
}

export class FakePlatformSender implements PlatformSender {
  calls: Array<{ platform: string; input: PlatformSendInput }> = [];

  async send(platform: string, input: PlatformSendInput): Promise<void> {
    this.calls.push({ platform, input });
  }
}

export class FakeEvents implements EventPublisher {
  items: Array<{ type: string; data: unknown }> = [];

  publish(type: string, data: unknown): void {
    this.items.push({ type, data });
  }
}
