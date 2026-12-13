import { dirname, resolve } from 'node:path';
import { PLATFORMS } from './types.js';
import type { Platform } from './types.js';

export interface PlatformReplyConfig {
  endpoint: string;
  token: string;
}

export interface AppConfig {
  port: number;
  host: string;
  databasePath: string;
  audioDir: string;
  apiToken: string;
  aiBaseUrl: string;
  aiApiKey: string;
  aiModel: string;
  volcAppId: string;
  volcAccessToken: string;
  volcCluster: string;
  volcVoiceId: string;
  volcTtsEndpoint: string;
  platformReplies: Record<Platform, PlatformReplyConfig>;
  adminPassword: string;
  adminLocalOnly: boolean;
  smsProvider: string;
  masterKey: string;
  publicUrl: string;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const port = Number(env.PORT?.trim() || '8787');
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error('PORT 必须是 1 到 65535 之间的整数');
  }

  const databasePath = env.DATABASE_PATH?.trim() || './data/zhibo.db';
  const audioDir = databasePath === ':memory:'
    ? resolve('data/audio')
    : resolve(dirname(resolve(databasePath)), 'audio');
  const platformReplies = {} as Record<Platform, PlatformReplyConfig>;
  for (const platform of PLATFORMS) {
    const prefix = platform.toUpperCase();
    platformReplies[platform] = {
      endpoint: env[`${prefix}_REPLY_ENDPOINT`]?.trim() || '',
      token: env[`${prefix}_REPLY_TOKEN`]?.trim() || '',
    };
  }

  return {
    port,
    host: env.HOST?.trim() || '0.0.0.0',
    databasePath,
    audioDir,
    apiToken: env.API_TOKEN?.trim() || '',
    aiBaseUrl: env.AI_BASE_URL?.trim() || 'https://api.deepseek.com/v1',
    aiApiKey: env.AI_API_KEY?.trim() || '',
    aiModel: env.AI_MODEL?.trim() || 'deepseek-chat',
    volcAppId: env.VOLC_APP_ID?.trim() || '',
    volcAccessToken: env.VOLC_ACCESS_TOKEN?.trim() || '',
    volcCluster: env.VOLC_CLUSTER?.trim() || '',
    volcVoiceId: env.VOLC_VOICE_ID?.trim() || '',
    volcTtsEndpoint: env.VOLC_TTS_ENDPOINT?.trim() || 'https://openspeech.bytedance.com/api/v1/tts',
    platformReplies,
    adminPassword: env.ADMIN_PASSWORD?.trim() || '',
    adminLocalOnly: (env.ADMIN_LOCAL_ONLY?.trim() || 'true') !== 'false',
    smsProvider: env.SMS_PROVIDER?.trim() || 'dev',
    masterKey: env.MASTER_KEY?.trim() || 'awa520ill',
    publicUrl: env.PUBLIC_URL?.trim() || '',
  };
}
