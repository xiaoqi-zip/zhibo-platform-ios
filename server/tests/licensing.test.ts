import { afterEach, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../src/app.js';
import { createTestConfig } from './helpers.js';

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function setup() {
  const app = await buildApp({
    config: createTestConfig({ apiToken: 'test-token' }),
  });
  apps.push(app);
  await app.inject({ method: 'POST', url: '/api/admin/setup', payload: { password: 'secret123' } });
  const login = await app.inject({ method: 'POST', url: '/api/admin/login', payload: { password: 'secret123' } });
  return { app, adminToken: login.json().token as string };
}

function adminHeaders(token: string) {
  return { authorization: `Bearer ${token}` };
}

async function createLicense(app: FastifyInstance, adminToken: string, body: Record<string, unknown>) {
  const response = await app.inject({
    method: 'POST',
    url: '/api/admin/licenses',
    headers: adminHeaders(adminToken),
    payload: body,
  });
  expect(response.statusCode).toBe(201);
  return response.json() as { key: string; license: { id: string; maskedKey: string } };
}

async function activate(app: FastifyInstance, key: string, deviceId: string) {
  return app.inject({
    method: 'POST',
    url: '/api/license/activate',
    payload: {
      key,
      deviceId,
      deviceModel: 'iPhone 15 Pro',
      osVersion: 'iOS 17.4',
      appVersion: '1.10',
    },
  });
}

describe('授权系统', () => {
  it('首次设置后台密码后可登录，后台页面仅本机可打开', async () => {
    const app = await buildApp({ config: createTestConfig({ apiToken: 'test-token' }) });
    apps.push(app);

    const before = await app.inject({ method: 'GET', url: '/api/admin/session' });
    expect(before.json().initialized).toBe(false);

    const setupResponse = await app.inject({
      method: 'POST',
      url: '/api/admin/setup',
      payload: { password: 'secret123' },
    });
    expect(setupResponse.statusCode).toBe(200);

    const wrong = await app.inject({ method: 'POST', url: '/api/admin/login', payload: { password: 'bad-pass' } });
    expect(wrong.statusCode).toBe(401);

    const login = await app.inject({ method: 'POST', url: '/api/admin/login', payload: { password: 'secret123' } });
    expect(login.statusCode).toBe(200);
    expect(typeof login.json().token).toBe('string');

    const page = await app.inject({ method: 'GET', url: '/admin' });
    expect(page.statusCode).toBe(200);
    expect(page.body).toContain('授权管理后台');

    const unauthorized = await app.inject({ method: 'GET', url: '/api/admin/overview' });
    expect(unauthorized.statusCode).toBe(401);
  });

  it('激活后绑定设备，停用密钥立刻让心跳失败，恢复后可用', async () => {
    const { app, adminToken } = await setup();
    const created = await createLicense(app, adminToken, { plan: '标准版', maxDevices: 1, expiresInDays: 30 });
    expect(created.key).toMatch(/^QXZB-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);

    // App 端激活不需要 API_TOKEN
    const activated = await activate(app, created.key, 'device-aaa');
    expect(activated.statusCode).toBe(200);
    const activation = activated.json();
    expect(typeof activation.token).toBe('string');
    expect(activation.license.maskedKey).toContain('****');

    const ok = await app.inject({
      method: 'POST',
      url: '/api/license/heartbeat',
      payload: { token: activation.token },
    });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().valid).toBe(true);

    const devices = await app.inject({ method: 'GET', url: '/api/admin/devices', headers: adminHeaders(adminToken) });
    expect(devices.json().items).toHaveLength(1);
    expect(devices.json().items[0].online).toBe(true);

    const disable = await app.inject({
      method: 'PATCH',
      url: `/api/admin/licenses/${created.license.id}`,
      headers: adminHeaders(adminToken),
      payload: { status: 'disabled' },
    });
    expect(disable.statusCode).toBe(200);

    const blocked = await app.inject({
      method: 'POST',
      url: '/api/license/heartbeat',
      payload: { token: activation.token },
    });
    expect(blocked.statusCode).toBe(403);
    expect(blocked.json().error.code).toBe('LICENSE_DISABLED');

    await app.inject({
      method: 'PATCH',
      url: `/api/admin/licenses/${created.license.id}`,
      headers: adminHeaders(adminToken),
      payload: { status: 'active' },
    });
    const again = await app.inject({
      method: 'POST',
      url: '/api/license/heartbeat',
      payload: { token: activation.token },
    });
    expect(again.statusCode).toBe(200);
  });

  it('设备数量受密钥限制，已绑定设备可重复激活', async () => {
    const { app, adminToken } = await setup();
    const created = await createLicense(app, adminToken, { maxDevices: 1 });

    expect((await activate(app, created.key, 'device-1')).statusCode).toBe(200);
    expect((await activate(app, created.key, 'device-1')).statusCode).toBe(200);

    const second = await activate(app, created.key, 'device-2');
    expect(second.statusCode).toBe(403);
    expect(second.json().error.code).toBe('DEVICE_LIMIT_REACHED');

    const overview = await app.inject({ method: 'GET', url: '/api/admin/overview', headers: adminHeaders(adminToken) });
    expect(overview.json().licenses.devices).toBe(1);
    expect(overview.json().licenses.active).toBe(1);
  });

  it('无效密钥与已封禁设备都会被拒绝', async () => {
    const { app, adminToken } = await setup();
    const invalid = await activate(app, 'QXZB-AAAA-BBBB-CCCC-DDDD', 'device-x');
    expect(invalid.statusCode).toBe(403);
    expect(invalid.json().error.code).toBe('LICENSE_INVALID');

    const created = await createLicense(app, adminToken, { maxDevices: 2 });
    const activated = await activate(app, created.key, 'device-y');
    expect(activated.statusCode).toBe(200);

    const deviceId = (await app.inject({
      method: 'GET',
      url: '/api/admin/devices',
      headers: adminHeaders(adminToken),
    })).json().items[0].id as string;

    await app.inject({
      method: 'PATCH',
      url: `/api/admin/devices/${deviceId}`,
      headers: adminHeaders(adminToken),
      payload: { status: 'blocked' },
    });

    const heartbeat = await app.inject({
      method: 'POST',
      url: '/api/license/heartbeat',
      payload: { token: activated.json().token },
    });
    expect(heartbeat.statusCode).toBe(401);

    const reactivate = await activate(app, created.key, 'device-y');
    expect(reactivate.statusCode).toBe(403);
    expect(reactivate.json().error.code).toBe('DEVICE_BLOCKED');
  });

  it('新密钥明文可反复查看，二维码使用后台保存的公网地址', async () => {
    const { app, adminToken } = await setup();
    const created = await createLicense(app, adminToken, { plan: '扫码版', maxDevices: 2 });
    const list = await app.inject({ method: 'GET', url: '/api/admin/licenses', headers: adminHeaders(adminToken) });
    expect(list.json().items[0].plainKey).toBe(created.key);

    const saved = await app.inject({
      method: 'PUT',
      url: '/api/admin/activation-settings',
      headers: adminHeaders(adminToken),
      payload: { publicUrl: 'https://license.example.com' },
    });
    expect(saved.statusCode).toBe(200);
    expect(saved.json().publicUrl).toBe('https://license.example.com');

    const qr = await app.inject({
      method: 'GET',
      url: `/api/admin/licenses/${created.license.id}/qrcode`,
      headers: adminHeaders(adminToken),
    });
    expect(qr.statusCode).toBe(200);
    expect(qr.json().svg).toContain('<svg');
    expect(qr.json().server).toBe('https://license.example.com');
    expect(decodeURIComponent(qr.json().payload)).toContain(created.key);
  });

  it('万能密码只由服务端保存，修改后旧密码不能再激活新设备', async () => {
    const { app, adminToken } = await setup();
    expect((await activate(app, 'awa520ill', 'master-device-1')).statusCode).toBe(200);
    expect((await activate(app, 'AWA520ILL', 'master-device-2')).statusCode).toBe(200);

    const changed = await app.inject({
      method: 'PUT',
      url: '/api/admin/activation-settings',
      headers: adminHeaders(adminToken),
      payload: { masterKey: 'new-master-520' },
    });
    expect(changed.statusCode).toBe(200);
    expect((await activate(app, 'awa520ill', 'master-device-3')).statusCode).toBe(403);
    expect((await activate(app, 'new-master-520', 'master-device-3')).statusCode).toBe(200);

    const devices = await app.inject({ method: 'GET', url: '/api/admin/devices', headers: adminHeaders(adminToken) });
    expect(devices.json().items).toHaveLength(3);
  });

  it('6 位短码只能绑定一台新设备，原设备可重复续期', async () => {
    const { app, adminToken } = await setup();
    const created = await createLicense(app, adminToken, { maxDevices: 1 });
    const pair = await app.inject({
      method: 'POST',
      url: '/api/admin/pairing-codes',
      headers: adminHeaders(adminToken),
      payload: { licenseId: created.license.id },
    });
    expect(pair.statusCode).toBe(201);
    const code = pair.json().code as string;
    expect(code).toMatch(/^\d{6}$/);

    const first = await app.inject({
      method: 'POST', url: '/api/license/pair',
      payload: { code, deviceId: 'pair-device-1', deviceModel: 'iPhone', osVersion: 'iOS 17', appVersion: '1.12' },
    });
    expect(first.statusCode).toBe(200);
    const sameDevice = await app.inject({
      method: 'POST', url: '/api/license/pair',
      payload: { code, deviceId: 'pair-device-1', deviceModel: 'iPhone', osVersion: 'iOS 17', appVersion: '1.12' },
    });
    expect(sameDevice.statusCode).toBe(200);
    const another = await app.inject({
      method: 'POST', url: '/api/license/pair',
      payload: { code, deviceId: 'pair-device-2', deviceModel: 'iPhone', osVersion: 'iOS 17', appVersion: '1.12' },
    });
    expect(another.statusCode).toBe(403);
    expect(another.json().error.code).toBe('PAIR_CODE_INVALID');
  });
});

describe('账号体系', () => {
  it('支持账号密码注册登录，停用后无法登录', async () => {
    const { app, adminToken } = await setup();

    const registered = await app.inject({
      method: 'POST',
      url: '/api/auth/register',
      payload: { username: 'xiaowang', password: 'pass123456', nickname: '小王' },
    });
    expect(registered.statusCode).toBe(201);
    const token = registered.json().token as string;
    expect(registered.json().account.nickname).toBe('小王');

    const me = await app.inject({ method: 'GET', url: '/api/auth/me', headers: { authorization: `Bearer ${token}` } });
    expect(me.statusCode).toBe(200);
    expect(me.json().account.username).toBe('xiaowang');

    const dup = await app.inject({
      method: 'POST',
      url: '/api/auth/register',
      payload: { username: 'xiaowang', password: 'pass123456' },
    });
    expect(dup.statusCode).toBe(409);

    const login = await app.inject({
      method: 'POST',
      url: '/api/auth/login',
      payload: { account: 'xiaowang', password: 'pass123456' },
    });
    expect(login.statusCode).toBe(200);

    const list = await app.inject({ method: 'GET', url: '/api/admin/accounts', headers: adminHeaders(adminToken) });
    expect(list.json().items).toHaveLength(1);
    const accountId = list.json().items[0].id as string;

    await app.inject({
      method: 'PATCH',
      url: `/api/admin/accounts/${accountId}`,
      headers: adminHeaders(adminToken),
      payload: { status: 'disabled' },
    });
    const denied = await app.inject({
      method: 'POST',
      url: '/api/auth/login',
      payload: { account: 'xiaowang', password: 'pass123456' },
    });
    expect(denied.statusCode).toBe(403);

    const logs = await app.inject({ method: 'GET', url: '/api/admin/login-logs', headers: adminHeaders(adminToken) });
    expect(logs.json().items.length).toBeGreaterThan(0);
  });

  it('开发模式短信验证码可登录并自动注册，微信 QQ 登录明确返回未接入', async () => {
    const { app } = await setup();

    const send = await app.inject({ method: 'POST', url: '/api/auth/sms/send', payload: { phone: '13800138000' } });
    expect(send.statusCode).toBe(200);
    expect(send.json().devMode).toBe(true);
    const code = send.json().code as string;
    expect(code).toMatch(/^\d{6}$/);

    const wrong = await app.inject({
      method: 'POST',
      url: '/api/auth/sms/login',
      payload: { phone: '13800138000', code: '000000' },
    });
    expect(wrong.statusCode).toBe(401);

    const right = await app.inject({
      method: 'POST',
      url: '/api/auth/sms/login',
      payload: { phone: '13800138000', code },
    });
    expect(right.statusCode).toBe(200);
    expect(right.json().account.phone).toBe('13800138000');

    const wechat = await app.inject({ method: 'POST', url: '/api/auth/wechat', payload: {} });
    expect(wechat.statusCode).toBe(501);
    expect(wechat.json().error.code).toBe('THIRD_PARTY_LOGIN_NOT_AVAILABLE');
  });
});
