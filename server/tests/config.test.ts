import { describe, expect, it } from 'vitest';
import { loadConfig } from '../src/config.js';

describe('loadConfig', () => {
  it('提供要求的默认值且不生成真实密钥', () => {
    const config = loadConfig({});
    expect(config.port).toBe(8787);
    expect(config.host).toBe('0.0.0.0');
    expect(config.aiBaseUrl).toBe('https://api.deepseek.com/v1');
    expect(config.aiModel).toBe('deepseek-chat');
    expect(config.volcTtsEndpoint).toBe('https://openspeech.bytedance.com/api/v1/tts');
    expect(config.apiToken).toBe('');
    expect(config.aiApiKey).toBe('');
    expect(config.volcAccessToken).toBe('');
  });

  it('读取平台显式回复配置', () => {
    const config = loadConfig({
      DOUYIN_REPLY_ENDPOINT: 'https://example.test/reply',
      DOUYIN_REPLY_TOKEN: 'token',
    });
    expect(config.platformReplies.douyin).toEqual({
      endpoint: 'https://example.test/reply',
      token: 'token',
    });
    expect(config.platformReplies.custom.endpoint).toBe('');
  });
});
