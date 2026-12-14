import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import QRCode from 'qrcode';
import type { DatabaseSync } from 'node:sqlite';
import type { AppConfig } from './config.js';
import type { AccountStore } from './accounts.js';
import { hashPassword, verifyPasswordHash } from './accounts.js';
import type { LicenseStore } from './licensing.js';
import { AppError } from './errors.js';

const ADMIN_SESSION_TTL_MS = 12 * 60 * 60 * 1000;
const ADMIN_USERNAME = 'admin';

interface AdminUserRow {
  id: string;
  username: string;
  password_hash: string;
  created_at: number;
  updated_at: number;
}

export interface AdminIdentity {
  id: string;
  username: string;
}

export interface AuditLog {
  id: string;
  adminId: string | null;
  action: string;
  target: string | null;
  detail: string | null;
  ip: string | null;
  createdAt: number;
}

function sha256(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

export class AdminStore {
  constructor(private readonly db: DatabaseSync) {}

  get(username: string): AdminUserRow | undefined {
    return this.db.prepare('SELECT * FROM admin_users WHERE username = ?').get(username) as
      | AdminUserRow
      | undefined;
  }

  hasAdmin(): boolean {
    return Boolean(this.db.prepare('SELECT 1 FROM admin_users LIMIT 1').get());
  }

  /** 设置/重置后台密码（仅保留一个 admin 账号） */
  setPassword(password: string): void {
    const existing = this.get(ADMIN_USERNAME);
    const now = Date.now();
    if (existing) {
      this.db.prepare('UPDATE admin_users SET password_hash = ?, updated_at = ? WHERE id = ?')
        .run(hashPassword(password), now, existing.id);
      this.db.prepare('DELETE FROM admin_sessions WHERE admin_id = ?').run(existing.id);
      return;
    }
    this.db.prepare(`
      INSERT INTO admin_users (id, username, password_hash, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?)
    `).run(randomUUID(), ADMIN_USERNAME, hashPassword(password), now, now);
  }

  login(password: string, ip: string | null): string {
    const user = this.get(ADMIN_USERNAME);
    if (!user || !verifyPasswordHash(password, user.password_hash)) {
      throw new AppError(401, 'ADMIN_LOGIN_FAILED', '密码不正确');
    }
    const token = randomBytes(24).toString('hex');
    const now = Date.now();
    this.db.prepare(`
      INSERT INTO admin_sessions (token_hash, admin_id, ip, created_at, expires_at)
      VALUES (?, ?, ?, ?, ?)
    `).run(sha256(token), user.id, ip, now, now + ADMIN_SESSION_TTL_MS);
    return token;
  }

  authenticate(token: string): AdminIdentity | null {
    const row = this.db.prepare(`
      SELECT u.id, u.username FROM admin_sessions s
      JOIN admin_users u ON u.id = s.admin_id
      WHERE s.token_hash = ? AND s.expires_at > ?
    `).get(sha256(token), Date.now()) as { id: string; username: string } | undefined;
    return row ?? null;
  }

  logout(token: string): void {
    this.db.prepare('DELETE FROM admin_sessions WHERE token_hash = ?').run(sha256(token));
  }

  audit(entry: {
    adminId: string | null;
    action: string;
    target: string | null;
    detail: string | null;
    ip: string | null;
  }): void {
    this.db.prepare(`
      INSERT INTO admin_audit_logs (id, admin_id, action, target, detail, ip, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).run(randomUUID(), entry.adminId, entry.action, entry.target, entry.detail, entry.ip, Date.now());
  }

  listAudit(limit = 200): AuditLog[] {
    const rows = this.db.prepare(`
      SELECT id, admin_id, action, target, detail, ip, created_at
      FROM admin_audit_logs ORDER BY created_at DESC LIMIT ?
    `).all(limit) as Array<{
      id: string;
      admin_id: string | null;
      action: string;
      target: string | null;
      detail: string | null;
      ip: string | null;
      created_at: number;
    }>;
    return rows.map((row) => ({
      id: row.id,
      adminId: row.admin_id,
      action: row.action,
      target: row.target,
      detail: row.detail,
      ip: row.ip,
      createdAt: row.created_at,
    }));
  }
}

function isLoopback(ip: string | undefined): boolean {
  if (!ip) return false;
  return ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';
}

function bodyObject(body: unknown): Record<string, unknown> {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new AppError(400, 'INVALID_REQUEST', '请求体必须是 JSON 对象');
  }
  return body as Record<string, unknown>;
}

function optionalString(value: unknown, name: string, maxLength: number): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw new AppError(400, 'INVALID_REQUEST', `${name} 必须是字符串`);
  const trimmed = value.trim();
  if (Array.from(trimmed).length > maxLength) {
    throw new AppError(400, 'INVALID_REQUEST', `${name} 不能超过 ${maxLength} 个字符`);
  }
  return trimmed || null;
}

function requireString(value: unknown, name: string, minLength: number, maxLength: number): string {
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

function optionalInteger(value: unknown, name: string, min: number, max: number): number | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) {
    throw new AppError(400, 'INVALID_REQUEST', `${name} 必须是 ${min} 到 ${max} 之间的整数`);
  }
  return value;
}

const ADMIN_HTML_PATH = fileURLToPath(new URL('../public/admin/index.html', import.meta.url));

export interface AdminDeps {
  config: AppConfig;
  admin: AdminStore;
  licensing: LicenseStore;
  accounts: AccountStore;
  startedAt: number;
}

export function registerAdminRoutes(app: FastifyInstance, deps: AdminDeps): void {
  const { config, admin, licensing, accounts } = deps;

  if (config.adminPassword) {
    admin.setPassword(config.adminPassword);
  }

  function assertLocal(request: FastifyRequest): void {
    if (config.adminLocalOnly && !isLoopback(request.ip)) {
      throw new AppError(403, 'ADMIN_LOCAL_ONLY', '管理后台只允许在这台电脑上访问');
    }
  }

  function requireAdmin(request: FastifyRequest): AdminIdentity {
    assertLocal(request);
    const header = request.headers.authorization;
    const token = header?.startsWith('Bearer ') ? header.slice(7) : '';
    const identity = token ? admin.authenticate(token) : null;
    if (!identity) throw new AppError(401, 'ADMIN_UNAUTHORIZED', '后台登录已失效，请重新登录');
    return identity;
  }

  function guardAdmin(request: FastifyRequest): void {
    request.admin = requireAdmin(request);
  }

  function actor(request: FastifyRequest): AdminIdentity {
    return request.admin as AdminIdentity;
  }

  function clientIp(request: FastifyRequest): string | null {
    return request.ip || null;
  }

  // 管理后台网页本体（只在本机可打开）
  const sendAdminPage = async (request: FastifyRequest, reply: FastifyReply) => {
    assertLocal(request);
    try {
      const html = readFileSync(ADMIN_HTML_PATH, 'utf8');
      reply.type('text/html; charset=utf-8').header('Cache-Control', 'no-store').send(html);
    } catch {
      throw new AppError(500, 'ADMIN_PAGE_MISSING', '后台页面文件缺失：public/admin/index.html');
    }
  };
  app.get('/admin', sendAdminPage);
  app.get('/admin/', sendAdminPage);

  // 首次使用：设置后台密码（只有本机、且尚未设置密码时可用）
  app.post('/api/admin/setup', async (request) => {
    assertLocal(request);
    if (admin.hasAdmin()) {
      throw new AppError(409, 'ADMIN_ALREADY_INITIALIZED', '后台密码已设置，如需重置请修改服务端 ADMIN_PASSWORD');
    }
    const body = bodyObject(request.body);
    const password = requireString(body.password, 'password', 6, 64);
    admin.setPassword(password);
    admin.audit({
      adminId: null,
      action: 'admin.setup',
      target: ADMIN_USERNAME,
      detail: '首次设置后台密码',
      ip: clientIp(request),
    });
    return { ok: true };
  });

  app.get('/api/admin/session', async (request) => {
    const header = request.headers.authorization;
    const token = header?.startsWith('Bearer ') ? header.slice(7) : '';
    const identity = token ? admin.authenticate(token) : null;
    return { initialized: admin.hasAdmin(), authenticated: Boolean(identity) };
  });

  app.post('/api/admin/login', async (request) => {
    assertLocal(request);
    const body = bodyObject(request.body);
    const password = requireString(body.password, 'password', 1, 64);
    const token = admin.login(password, clientIp(request));
    admin.audit({
      adminId: null,
      action: 'admin.login',
      target: ADMIN_USERNAME,
      detail: '后台登录',
      ip: clientIp(request),
    });
    return { token, expiresInSeconds: Math.floor(ADMIN_SESSION_TTL_MS / 1000) };
  });

  app.post('/api/admin/logout', { preHandler: guardAdmin }, async (request) => {
    const header = request.headers.authorization;
    const token = header?.startsWith('Bearer ') ? header.slice(7) : '';
    if (token) admin.logout(token);
    return { ok: true };
  });

  // 中间件：所有 /api/admin/* 业务接口必须带有效后台令牌
  app.addHook('preHandler', async (request) => {
    const pathname = new URL(request.url, 'http://localhost').pathname;
    if (!pathname.startsWith('/api/admin/')) return;
    if (pathname === '/api/admin/login' || pathname === '/api/admin/setup' || pathname === '/api/admin/session') return;
    if (pathname === '/api/admin/logout') return;
    request.admin = requireAdmin(request);
  });

  app.get('/api/admin/overview', async () => {
    const licenseStats = licensing.overview();
    const accountStats = accounts.overview();
    return {
      licenses: licenseStats,
      accounts: accountStats,
      server: {
        uptimeSeconds: Math.floor((Date.now() - deps.startedAt) / 1000),
        startedAt: deps.startedAt,
        adminLocalOnly: config.adminLocalOnly,
        smsMode: accounts.smsMode,
      },
    };
  });

  app.get('/api/admin/system', async (request) => {
    const identity = requireAdmin(request);
    return {
      version: '1.12.0',
      node: process.version,
      platform: process.platform,
      uptimeSeconds: Math.floor((Date.now() - deps.startedAt) / 1000),
      admin: identity.username,
      adminLocalOnly: config.adminLocalOnly,
      localIpNotice: config.adminLocalOnly
        ? '后台已在“仅本机”模式下运行，其他设备无法打开此页面'
        : '后台允许局域网访问，建议仅在可信网络使用',
      sms: {
        mode: accounts.smsMode,
        notice: accounts.smsMode === 'dev'
          ? '短信为开发模式：验证码写入服务端日志并回传给 App，尚未接入真实短信服务商'
          : '短信服务商已配置',
      },
      wechat: { available: false, notice: '微信登录需企业主体在微信开放平台申请移动应用，个人开发者暂不可用' },
      qq: { available: false, notice: 'QQ 登录需在 QQ 互联申请应用，个人开发者基本无法通过审核' },
    };
  });

  app.get('/api/admin/licenses', async () => ({ items: licensing.list() }));

  app.get('/api/admin/activation-settings', async () => licensing.getSettings());

  app.put('/api/admin/activation-settings', async (request) => {
    const identity = actor(request);
    const body = bodyObject(request.body);
    const patch: { publicUrl?: string; masterKey?: string } = {};
    if ('publicUrl' in body) patch.publicUrl = optionalString(body.publicUrl, 'publicUrl', 300) || '';
    if ('masterKey' in body) patch.masterKey = requireString(body.masterKey, 'masterKey', 6, 64);
    const updated = licensing.updateSettings(patch);
    admin.audit({
      adminId: identity.id,
      action: 'activation.settings',
      target: 'activation',
      detail: `更新激活设置（公网地址：${updated.publicUrl || '未设置'}；万能密码已${patch.masterKey ? '修改' : '保留'}）`,
      ip: clientIp(request),
    });
    return updated;
  });

  app.get('/api/admin/pairing-codes', async () => ({ items: licensing.listPairingCodes() }));

  app.post('/api/admin/pairing-codes', async (request, reply) => {
    const identity = actor(request);
    const body = bodyObject(request.body);
    const created = licensing.createPairingCode(requireString(body.licenseId, 'licenseId', 1, 80));
    admin.audit({
      adminId: identity.id,
      action: 'pairing.create',
      target: created.licenseId,
      detail: `生成 6 位短码 ${created.code}，5 分钟内有效`,
      ip: clientIp(request),
    });
    reply.code(201);
    return created;
  });

  app.get('/api/admin/licenses/:id/qrcode', async (request) => {
    const { id } = request.params as { id: string };
    const license = licensing.get(id);
    if (!license) throw new AppError(404, 'LICENSE_NOT_FOUND', '密钥不存在');
    if (!license.plainKey) {
      throw new AppError(409, 'LICENSE_PLAIN_KEY_UNAVAILABLE', '旧版密钥没有保存明文，请新建密钥后再生成二维码');
    }
    const configured = licensing.getSettings().publicUrl;
    const server = configured || `http://${request.headers.host || '127.0.0.1:8787'}`;
    const payload = `qixizhibo://activate?server=${encodeURIComponent(server)}&key=${encodeURIComponent(license.plainKey)}`;
    const svg = await QRCode.toString(payload, { type: 'svg', errorCorrectionLevel: 'M', margin: 2, width: 320 });
    return { payload, server, svg };
  });

  app.post('/api/admin/licenses', async (request, reply) => {
    const identity = actor(request);
    const body = bodyObject(request.body);
    const plan = optionalString(body.plan, 'plan', 40) || '标准版';
    const note = optionalString(body.note, 'note', 200);
    const maxDevices = optionalInteger(body.maxDevices, 'maxDevices', 1, 50) ?? 1;
    const expiresInDays = optionalInteger(body.expiresInDays, 'expiresInDays', 0, 3650);
    const expiresAt = expiresInDays && expiresInDays > 0
      ? Date.now() + expiresInDays * 24 * 60 * 60 * 1000
      : null;
    const created = licensing.create({ plan, note, maxDevices, expiresAt });
    admin.audit({
      adminId: identity.id,
      action: 'license.create',
      target: created.license.id,
      detail: `生成密钥 ${created.license.maskedKey}（${plan}，${maxDevices} 台设备）`,
      ip: clientIp(request),
    });
    reply.code(201);
    return { license: created.license, key: created.key };
  });

  app.patch('/api/admin/licenses/:id', async (request) => {
    const identity = actor(request);
    const { id } = request.params as { id: string };
    const body = bodyObject(request.body);
    const patch: Parameters<LicenseStore['update']>[1] = {};
    if ('plan' in body) patch.plan = requireString(body.plan, 'plan', 1, 40);
    if ('note' in body) patch.note = optionalString(body.note, 'note', 200);
    if ('maxDevices' in body) patch.maxDevices = optionalInteger(body.maxDevices, 'maxDevices', 1, 50);
    if ('expiresAt' in body) {
      if (body.expiresAt === null) patch.expiresAt = null;
      else if (typeof body.expiresAt === 'number' && Number.isFinite(body.expiresAt)) patch.expiresAt = body.expiresAt;
      else throw new AppError(400, 'INVALID_REQUEST', 'expiresAt 必须是时间戳或 null');
    }
    if ('status' in body) {
      if (body.status !== 'active' && body.status !== 'disabled') {
        throw new AppError(400, 'INVALID_REQUEST', 'status 只能是 active 或 disabled');
      }
      patch.status = body.status;
    }
    const updated = licensing.update(id, patch);
    if (!updated) throw new AppError(404, 'LICENSE_NOT_FOUND', '密钥不存在');
    admin.audit({
      adminId: identity.id,
      action: patch.status ? `license.${patch.status === 'active' ? 'enable' : 'disable'}` : 'license.update',
      target: id,
      detail: `更新密钥 ${updated.maskedKey}`,
      ip: clientIp(request),
    });
    return updated;
  });

  app.delete('/api/admin/licenses/:id', async (request, reply) => {
    const identity = actor(request);
    const { id } = request.params as { id: string };
    const existing = licensing.get(id);
    if (!existing || !licensing.remove(id)) throw new AppError(404, 'LICENSE_NOT_FOUND', '密钥不存在');
    admin.audit({
      adminId: identity.id,
      action: 'license.delete',
      target: id,
      detail: `删除密钥 ${existing.maskedKey}（同时解绑其设备）`,
      ip: clientIp(request),
    });
    reply.code(204).send();
  });

  app.get('/api/admin/devices', async (request) => {
    const query = request.query as { licenseId?: string };
    return { items: licensing.listDevices(query.licenseId) };
  });

  app.patch('/api/admin/devices/:id', async (request) => {
    const identity = actor(request);
    const { id } = request.params as { id: string };
    const body = bodyObject(request.body);
    if (body.status !== 'active' && body.status !== 'blocked') {
      throw new AppError(400, 'INVALID_REQUEST', 'status 只能是 active 或 blocked');
    }
    const updated = licensing.setDeviceStatus(id, body.status);
    if (!updated) throw new AppError(404, 'DEVICE_NOT_FOUND', '设备不存在');
    admin.audit({
      adminId: identity.id,
      action: body.status === 'blocked' ? 'device.block' : 'device.unblock',
      target: id,
      detail: `${body.status === 'blocked' ? '封禁' : '解封'}设备 ${updated.deviceModel}（${updated.deviceId}）`,
      ip: clientIp(request),
    });
    return updated;
  });

  app.delete('/api/admin/devices/:id', async (request, reply) => {
    const identity = actor(request);
    const { id } = request.params as { id: string };
    if (!licensing.removeDevice(id)) throw new AppError(404, 'DEVICE_NOT_FOUND', '设备不存在');
    admin.audit({
      adminId: identity.id,
      action: 'device.unbind',
      target: id,
      detail: '解绑设备，释放授权名额',
      ip: clientIp(request),
    });
    reply.code(204).send();
  });

  app.get('/api/admin/accounts', async () => ({ items: accounts.list() }));

  app.patch('/api/admin/accounts/:id', async (request) => {
    const identity = actor(request);
    const { id } = request.params as { id: string };
    const body = bodyObject(request.body);
    if (body.status !== 'active' && body.status !== 'disabled') {
      throw new AppError(400, 'INVALID_REQUEST', 'status 只能是 active 或 disabled');
    }
    const updated = accounts.setStatus(id, body.status);
    if (!updated) throw new AppError(404, 'ACCOUNT_NOT_FOUND', '账号不存在');
    admin.audit({
      adminId: identity.id,
      action: body.status === 'active' ? 'account.enable' : 'account.disable',
      target: id,
      detail: `${body.status === 'active' ? '恢复' : '停用'}账号 ${updated.nickname}`,
      ip: clientIp(request),
    });
    return updated;
  });

  app.get('/api/admin/login-logs', async (request) => {
    const query = request.query as { limit?: string };
    const limit = Math.min(Math.max(Number(query.limit) || 200, 1), 500);
    return { items: accounts.listLoginLogs(limit) };
  });

  app.get('/api/admin/audit-logs', async (request) => {
    const query = request.query as { limit?: string };
    const limit = Math.min(Math.max(Number(query.limit) || 200, 1), 500);
    return { items: admin.listAudit(limit) };
  });
}

declare module 'fastify' {
  interface FastifyRequest {
    admin?: AdminIdentity;
  }
}
