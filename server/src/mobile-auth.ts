import type { FastifyInstance, FastifyRequest } from 'fastify';
import { AppError } from './errors.js';
import type { AccountStore } from './accounts.js';
import type { LicenseActivation, LicenseStore } from './licensing.js';

function bodyObject(body: unknown): Record<string, unknown> {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new AppError(400, 'INVALID_REQUEST', '请求体必须是 JSON 对象');
  }
  return body as Record<string, unknown>;
}

function requireText(value: unknown, name: string, minLength: number, maxLength: number): string {
  if (typeof value !== 'string') throw new AppError(400, 'INVALID_REQUEST', `${name} 必须是字符串`);
  const trimmed = value.trim();
  if (Array.from(trimmed).length < minLength) {
    throw new AppError(400, 'INVALID_REQUEST', `${name} 至少需要 ${minLength} 个字符`);
  }
  if (Array.from(trimmed).length > maxLength) {
    throw new AppError(400, 'INVALID_REQUEST', `${name} 不能超过 ${maxLength} 个字符`);
  }
  return trimmed;
}

function optionalText(value: unknown, name: string, maxLength: number): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw new AppError(400, 'INVALID_REQUEST', `${name} 必须是字符串`);
  const trimmed = value.trim();
  if (Array.from(trimmed).length > maxLength) {
    throw new AppError(400, 'INVALID_REQUEST', `${name} 不能超过 ${maxLength} 个字符`);
  }
  return trimmed || null;
}

function bearer(request: FastifyRequest): string {
  const header = request.headers.authorization;
  if (!header?.startsWith('Bearer ')) throw new AppError(401, 'UNAUTHORIZED', '缺少 Authorization 头');
  return header.slice(7).trim();
}

function clientIp(request: FastifyRequest): string | null {
  return request.ip || null;
}

function deviceInfoOf(body: Record<string, unknown>): string | null {
  const model = typeof body.deviceModel === 'string' ? body.deviceModel.trim() : '';
  const os = typeof body.osVersion === 'string' ? body.osVersion.trim() : '';
  const app = typeof body.appVersion === 'string' ? body.appVersion.trim() : '';
  const text = [model, os, app ? `App ${app}` : ''].filter(Boolean).join(' / ');
  return text ? text.slice(0, 200) : null;
}

export interface MobileAuthDeps {
  licensing: LicenseStore;
  accounts: AccountStore;
}

function activationPayload(result: LicenseActivation) {
  return {
    token: result.token,
    tokenExpiresAt: result.tokenExpiresAt,
    license: {
      maskedKey: result.license.maskedKey,
      plan: result.license.plan,
      expiresAt: result.license.expiresAt,
      maxDevices: result.license.maxDevices,
    },
    device: result.device,
  };
}

/**
 * App 端公开接口：不需要 API_TOKEN（普通用户拿不到服务端密钥），
 * 但除激活外均需携带激活令牌 / 账号令牌。
 */
export function registerMobileAuthRoutes(app: FastifyInstance, deps: MobileAuthDeps): void {
  const { licensing, accounts } = deps;

  app.post('/api/license/activate', async (request) => {
    const body = bodyObject(request.body);
    const result = licensing.activate({
      key: requireText(body.key, 'key', 8, 64),
      deviceId: requireText(body.deviceId, 'deviceId', 4, 200),
      deviceModel: optionalText(body.deviceModel, 'deviceModel', 100) || '未知机型',
      osVersion: optionalText(body.osVersion, 'osVersion', 50) || '未知系统',
      appVersion: optionalText(body.appVersion, 'appVersion', 30) || '未知版本',
    });
    return activationPayload(result);
  });

  app.post('/api/license/pair', async (request) => {
    const body = bodyObject(request.body);
    const code = requireText(body.code, 'code', 6, 6);
    if (!/^\d{6}$/.test(code)) throw new AppError(400, 'INVALID_PAIR_CODE', '配对码必须是 6 位数字');
    const result = licensing.activateWithPairCode({
      code,
      deviceId: requireText(body.deviceId, 'deviceId', 4, 200),
      deviceModel: optionalText(body.deviceModel, 'deviceModel', 100) || '未知机型',
      osVersion: optionalText(body.osVersion, 'osVersion', 50) || '未知系统',
      appVersion: optionalText(body.appVersion, 'appVersion', 30) || '未知版本',
    });
    return activationPayload(result);
  });

  app.post('/api/license/heartbeat', async (request) => {
    const body = bodyObject(request.body);
    const token = typeof body.token === 'string' && body.token.trim()
      ? body.token.trim()
      : bearer(request);
    const result = licensing.heartbeat(token);
    return {
      valid: true,
      checkedAt: Date.now(),
      license: {
        maskedKey: result.license.maskedKey,
        plan: result.license.plan,
        expiresAt: result.license.expiresAt,
      },
      device: {
        deviceId: result.device.deviceId,
        status: result.device.status,
        lastSeenAt: result.device.lastSeenAt,
      },
    };
  });

  app.post('/api/auth/register', async (request, reply) => {
    const body = bodyObject(request.body);
    const password = requireText(body.password, 'password', 6, 64);
    const username = optionalText(body.username, 'username', 32);
    const phone = optionalText(body.phone, 'phone', 20);
    if (phone && !/^1\d{10}$/.test(phone)) {
      throw new AppError(400, 'INVALID_PHONE', '手机号格式不正确');
    }
    if (username && !/^[A-Za-z0-9_\u4e00-\u9fa5]{2,32}$/.test(username)) {
      throw new AppError(400, 'INVALID_USERNAME', '用户名只能是 2-32 位字母、数字、下划线或中文');
    }
    const result = accounts.register({
      username,
      phone,
      password,
      nickname: optionalText(body.nickname, 'nickname', 40),
      avatarUrl: optionalText(body.avatarUrl, 'avatarUrl', 500),
      ip: clientIp(request),
      deviceInfo: deviceInfoOf(body),
    });
    reply.code(201).send(result);
  });

  app.post('/api/auth/login', async (request) => {
    const body = bodyObject(request.body);
    return accounts.loginWithPassword({
      account: requireText(body.account, 'account', 2, 64),
      password: requireText(body.password, 'password', 1, 64),
      ip: clientIp(request),
      deviceInfo: deviceInfoOf(body),
    });
  });

  app.post('/api/auth/sms/send', async (request) => {
    const body = bodyObject(request.body);
    const phone = requireText(body.phone, 'phone', 11, 11);
    if (!/^1\d{10}$/.test(phone)) throw new AppError(400, 'INVALID_PHONE', '手机号格式不正确');
    return accounts.sendSmsCode(phone);
  });

  app.post('/api/auth/sms/login', async (request) => {
    const body = bodyObject(request.body);
    const phone = requireText(body.phone, 'phone', 11, 11);
    if (!/^1\d{10}$/.test(phone)) throw new AppError(400, 'INVALID_PHONE', '手机号格式不正确');
    return accounts.loginWithSmsCode({
      phone,
      code: requireText(body.code, 'code', 4, 8),
      ip: clientIp(request),
      deviceInfo: deviceInfoOf(body),
    });
  });

  app.get('/api/auth/me', async (request) => {
    const account = accounts.authenticate(bearer(request));
    if (!account) throw new AppError(401, 'ACCOUNT_SESSION_INVALID', '登录状态已失效，请重新登录');
    return { account };
  });

  app.post('/api/auth/logout', async (request) => {
    const token = bearer(request);
    accounts.logout(token);
    return { ok: true };
  });

  const thirdPartyUnavailable = async () => {
    throw new AppError(
      501,
      'THIRD_PARTY_LOGIN_NOT_AVAILABLE',
      '微信 / QQ 登录尚未接入：需要企业主体在微信开放平台、QQ 互联完成应用审核后才能调用',
    );
  };
  app.post('/api/auth/wechat', thirdPartyUnavailable);
  app.post('/api/auth/qq', thirdPartyUnavailable);
}
