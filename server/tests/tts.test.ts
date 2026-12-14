import { describe, expect, it, vi } from 'vitest';
import { VolcTtsClient } from '../src/tts.js';

const options = {
  appId: 'app-id',
  accessToken: 'access-token',
  cluster: 'volcano_tts',
  voiceId: 'voice-id',
  endpoint: 'https://example.test/custom-tts',
};

describe('VolcTtsClient', () => {
  it('按 openspeech JSON 协议请求并解码 mp3', async () => {
    const audio = Buffer.from('mp3-bytes');
    let url = '';
    let body: any;
    let headers: Record<string, string> = {};
    const fetchFake = vi.fn(async (input: unknown, init?: { body?: unknown; headers?: unknown }) => {
      url = String(input);
      body = JSON.parse(String(init?.body));
      headers = init?.headers as Record<string, string>;
      return new Response(JSON.stringify({ code: 3000, data: audio.toString('base64') }), {
        status: 200,
        headers: { 'content-type': 'application/json' },
      });
    });
    const client = new VolcTtsClient(options, fetchFake as unknown as typeof fetch);

    await expect(client.synthesize('你好，欢迎')).resolves.toEqual(audio);
    expect(url).toBe(options.endpoint);
    expect(headers.Authorization).toBe('Bearer;access-token');
    expect(body.app).toEqual({ appid: 'app-id', token: 'access-token', cluster: 'volcano_tts' });
    expect(body.user).toEqual({ uid: 'zhibo-platform-local' });
    expect(body.audio).toEqual({
      voice_type: 'voice-id',
      encoding: 'mp3',
      speed_ratio: 1,
      volume_ratio: 1,
      pitch_ratio: 1,
    });
    expect(body.request).toMatchObject({
      text: '你好，欢迎',
      text_type: 'plain',
      operation: 'query',
    });
    expect(body.request.reqid).toBeTypeOf('string');
  });

  it('服务返回非 3000 状态时抛出不含密钥的错误', async () => {
    const fetchFake = vi.fn(async () => new Response(JSON.stringify({ code: 4000, message: 'bad token' }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    }));
    const client = new VolcTtsClient(options, fetchFake as unknown as typeof fetch);
    await expect(client.synthesize('你好')).rejects.toThrow('TTS 服务返回错误');
    await expect(client.synthesize('你好')).rejects.not.toThrow('access-token');
  });
});
