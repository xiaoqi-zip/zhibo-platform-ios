import { createHash, randomBytes, randomInt, randomUUID, scryptSync, timingSafeEqual } from 'node:crypto';
import type { DatabaseSync } from 'node:sqlite';
import { AppError } from './errors.js';

const ACCOUNT_SESSION_TTL_MS = 30 * 24 * 60 * 60 * 1000;
const SMS_CODE_TTL_MS = 5 * 60 * 1000;
const SMS_RESEND_INTERVAL_MS = 60 * 1000;

export type AccountStatus = 'active' | 'disabled';

export interface Account {
  id: string;
  username: string | null;
  phone: string | null;
  nickname: string;
  avatarUrl: string | null;
  wechatBound: boolean;
  qqBound: boolean;
  status: AccountStatus;
  createdAt: number;
  updatedAt: number;
}

export interface LoginLog {
  id: string;
  accountId: string | null;
  kind: string;
  identifier: string | null;
  ip: string | null;
  deviceInfo: string | null;
  success: boolean;
  reason: string | null;
  createdAt: number;
}

interface AccountRow {
  id: string;
  username: string | null;
  phone: string | null;
  password_hash: string | null;
  nickname: string;
  avatar_url: string | null;
  wechat_openid: string | null;
  qq_openid: string | null;
  status: AccountStatus;
  created_at: number;
  updated_at: number;
}

interface LoginLogRow {
  id: string;
  account_id: string | null;
  kind: string;
  identifier: string | null;
  ip: string | null;
  device_info: string | null;
  success: number;
  reason: string | null;
  created_at: number;
}

export function hashPassword(password: string): string {
  const salt = randomBytes(16).toString('hex');
  const hash = scryptSync(password, salt, 64).toString('hex');
  return `scrypt$${salt}$${hash}`;
}

export function verifyPasswordHash(password: string, stored: string): boolean {
  const parts = stored.split('$');
  if (parts.length !== 3 || parts[0] !== 'scrypt') return false;
  const expected = Buffer.from(parts[2], 'hex');
  const actual = scryptSync(password, parts[1], 64);
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

function sha256(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

function mapAccount(row: AccountRow): Account {
  return {
    id: row.id,
    username: row.username,
    phone: row.phone,
    nickname: row.nickname,
    avatarUrl: row.avatar_url,
    wechatBound: Boolean(row.wechat_openid),
    qqBound: Boolean(row.qq_openid),
    status: row.status,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

function mapLoginLog(row: LoginLogRow): LoginLog {
  return {
    id: row.id,
    accountId: row.account_id,
    kind: row.kind,
    identifier: row.identifier,
    ip: row.ip,
    deviceInfo: row.device_info,
    success: Boolean(row.success),
    reason: row.reason,
    createdAt: row.created_at,
  };
}

export interface AuthResult {
  account: Account;
  token: string;
  tokenExpiresAt: number;
}

/** 短信通道：默认开发模式（验证码写日志并回传给本地调试用），可替换为真实服务商 */
export class SmsService {
  constructor(private readonly provider: string) {}

  get mode(): 'dev' | 'provider' {
    return this.provider === 'dev' ? 'dev' : 'provider';
  }

  async send(phone: string, code: string): Promise<void> {
    if (this.mode === 'dev') {
      console.log(`[短信开发模式] 手机号 ${phone} 的登录验证码为 ${code}（5 分钟内有效）`);
      return;
    }
    throw new AppError(
      503,
      'SMS_PROVIDER_NOT_CONFIGURED',
      '短信服务商尚未接通，请先在服务端配置短信通道（当前仅支持开发模式）',
    );
  }
}

export class AccountStore {
  private readonly sms: SmsService;

  constructor(private readonly db: DatabaseSync, smsProvider = 'dev') {
    this.sms = new SmsService(smsProvider);
  }

  get smsMode(): 'dev' | 'provider' {
    return this.sms.mode;
  }

  private findById(id: string): AccountRow | undefined {
    return this.db.prepare('SELECT * FROM accounts WHERE id = ?').get(id) as AccountRow | undefined;
  }

  private findByUsername(username: string): AccountRow | undefined {
    return this.db.prepare('SELECT * FROM accounts WHERE username = ?').get(username) as AccountRow | undefined;
  }

  private findByPhone(phone: string): AccountRow | undefined {
    return this.db.prepare('SELECT * FROM accounts WHERE phone = ?').get(phone) as AccountRow | undefined;
  }

  private issueToken(accountId: string): { token: string; tokenExpiresAt: number } {
    const token = randomBytes(24).toString('hex');
    const now = Date.now();
    const tokenExpiresAt = now + ACCOUNT_SESSION_TTL_MS;
    this.db.prepare(`
      INSERT INTO account_sessions (token_hash, account_id, created_at, expires_at)
      VALUES (?, ?, ?, ?)
    `).run(sha256(token), accountId, now, tokenExpiresAt);
    return { token, tokenExpiresAt };
  }

  log(entry: {
    accountId: string | null;
    kind: string;
    identifier: string | null;
    ip: string | null;
    deviceInfo: string | null;
    success: boolean;
    reason: string | null;
  }): void {
    this.db.prepare(`
      INSERT INTO login_logs (
        id, account_id, kind, identifier, ip, device_info, success, reason, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      randomUUID(),
      entry.accountId,
      entry.kind,
      entry.identifier,
      entry.ip,
      entry.deviceInfo,
      entry.success ? 1 : 0,
      entry.reason,
      Date.now(),
    );
  }

  register(input: {
    username: string | null;
    phone: string | null;
    password: string;
    nickname: string | null;
    avatarUrl: string | null;
    ip: string | null;
    deviceInfo: string | null;
  }): AuthResult {
    if (!input.username && !input.phone) {
      throw new AppError(400, 'IDENTIFIER_REQUIRED', '注册需要用户名或手机号');
    }
    if (input.username && this.findByUsername(input.username)) {
      throw new AppError(409, 'USERNAME_TAKEN', '该用户名已被注册');
    }
    if (input.phone && this.findByPhone(input.phone)) {
      throw new AppError(409, 'PHONE_TAKEN', '该手机号已被注册');
    }
    const now = Date.now();
    const id = randomUUID();
    const nickname = input.nickname || input.username || `用户${input.phone?.slice(-4) ?? ''}`;
    this.db.prepare(`
      INSERT INTO accounts (
        id, username, phone, password_hash, nickname, avatar_url,
        wechat_openid, qq_openid, status, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, 'active', ?, ?)
    `).run(
      id,
      input.username,
      input.phone,
      hashPassword(input.password),
      nickname,
      input.avatarUrl,
      now,
      now,
    );
    const token = this.issueToken(id);
    this.log({
      accountId: id,
      kind: 'register',
      identifier: input.phone || input.username,
      ip: input.ip,
      deviceInfo: input.deviceInfo,
      success: true,
      reason: null,
    });
    return { account: mapAccount(this.findById(id)!), ...token };
  }

  loginWithPassword(input: {
    account: string;
    password: string;
    ip: string | null;
    deviceInfo: string | null;
  }): AuthResult {
    const row = this.findByPhone(input.account) || this.findByUsername(input.account);
    if (!row || !row.password_hash || !verifyPasswordHash(input.password, row.password_hash)) {
      this.log({
        accountId: row?.id ?? null,
        kind: 'password',
        identifier: input.account,
        ip: input.ip,
        deviceInfo: input.deviceInfo,
        success: false,
        reason: row ? '密码错误' : '账号不存在',
      });
      throw new AppError(401, 'INVALID_CREDENTIALS', '账号或密码错误');
    }
    if (row.status === 'disabled') {
      this.log({
        accountId: row.id,
        kind: 'password',
        identifier: input.account,
        ip: input.ip,
        deviceInfo: input.deviceInfo,
        success: false,
        reason: '账号已停用',
      });
      throw new AppError(403, 'ACCOUNT_DISABLED', '该账号已被停用');
    }
    const token = this.issueToken(row.id);
    this.log({
      accountId: row.id,
      kind: 'password',
      identifier: input.account,
      ip: input.ip,
      deviceInfo: input.deviceInfo,
      success: true,
      reason: null,
    });
    return { account: mapAccount(this.findById(row.id)!), ...token };
  }

  /** 发送短信验证码；开发模式下验证码同时返回给调用方，便于在真机接通短信前自测 */
  async sendSmsCode(phone: string): Promise<{ devMode: boolean; code?: string; expiresInSeconds: number }> {
    const existing = this.db.prepare('SELECT sent_at FROM sms_codes WHERE phone = ?').get(phone) as
      | { sent_at: number }
      | undefined;
    if (existing && Date.now() - existing.sent_at < SMS_RESEND_INTERVAL_MS) {
      throw new AppError(429, 'SMS_TOO_FREQUENT', '验证码发送过于频繁，请 1 分钟后再试');
    }
    const code = String(randomInt(100000, 1000000));
    const now = Date.now();
    const expiresAt = now + SMS_CODE_TTL_MS;
    this.db.prepare(`
      INSERT INTO sms_codes (phone, code_hash, expires_at, attempts, sent_at)
      VALUES (?, ?, ?, 0, ?)
      ON CONFLICT(phone) DO UPDATE SET
        code_hash = excluded.code_hash,
        expires_at = excluded.expires_at,
        attempts = 0,
        sent_at = excluded.sent_at
    `).run(phone, sha256(code), expiresAt, now);
    await this.sms.send(phone, code);
    return {
      devMode: this.smsMode === 'dev',
      code: this.smsMode === 'dev' ? code : undefined,
      expiresInSeconds: Math.floor(SMS_CODE_TTL_MS / 1000),
    };
  }

  /** 手机号 + 验证码登录，未注册手机号自动创建账号 */
  loginWithSmsCode(input: {
    phone: string;
    code: string;
    ip: string | null;
    deviceInfo: string | null;
  }): AuthResult {
    const record = this.db.prepare('SELECT * FROM sms_codes WHERE phone = ?').get(input.phone) as
      | { phone: string; code_hash: string; expires_at: number; attempts: number; sent_at: number }
      | undefined;
    if (!record) throw new AppError(400, 'SMS_CODE_NOT_FOUND', '请先获取验证码');
    if (record.expires_at < Date.now()) {
      throw new AppError(400, 'SMS_CODE_EXPIRED', '验证码已过期，请重新获取');
    }
    if (record.attempts >= 5) throw new AppError(429, 'SMS_CODE_LOCKED', '验证码错误次数过多，请重新获取');
    const matches = sha256(input.code) === record.code_hash;
    if (!matches) {
      this.db.prepare('UPDATE sms_codes SET attempts = attempts + 1 WHERE phone = ?').run(input.phone);
      this.log({
        accountId: null,
        kind: 'sms',
        identifier: input.phone,
        ip: input.ip,
        deviceInfo: input.deviceInfo,
        success: false,
        reason: '验证码错误',
      });
      throw new AppError(401, 'SMS_CODE_INVALID', '验证码不正确');
    }
    this.db.prepare('DELETE FROM sms_codes WHERE phone = ?').run(input.phone);

    const existing = this.findByPhone(input.phone);
    if (existing) {
      if (existing.status === 'disabled') {
        throw new AppError(403, 'ACCOUNT_DISABLED', '该账号已被停用');
      }
      const token = this.issueToken(existing.id);
      this.log({
        accountId: existing.id,
        kind: 'sms',
        identifier: input.phone,
        ip: input.ip,
        deviceInfo: input.deviceInfo,
        success: true,
        reason: null,
      });
      return { account: mapAccount(this.findById(existing.id)!), ...token };
    }

    const now = Date.now();
    const id = randomUUID();
    this.db.prepare(`
      INSERT INTO accounts (
        id, username, phone, password_hash, nickname, avatar_url,
        wechat_openid, qq_openid, status, created_at, updated_at
      ) VALUES (?, NULL, ?, NULL, ?, NULL, NULL, NULL, 'active', ?, ?)
    `).run(id, input.phone, `用户${input.phone.slice(-4)}`, now, now);
    const token = this.issueToken(id);
    this.log({
      accountId: id,
      kind: 'sms',
      identifier: input.phone,
      ip: input.ip,
      deviceInfo: input.deviceInfo,
      success: true,
      reason: '手机号首次登录自动注册',
    });
    return { account: mapAccount(this.findById(id)!), ...token };
  }

  authenticate(token: string): Account | null {
    const row = this.db.prepare(`
      SELECT a.* FROM account_sessions s
      JOIN accounts a ON a.id = s.account_id
      WHERE s.token_hash = ? AND s.expires_at > ?
    `).get(sha256(token), Date.now()) as AccountRow | undefined;
    if (!row) return null;
    if (row.status === 'disabled') return null;
    return mapAccount(row);
  }

  logout(token: string): void {
    this.db.prepare('DELETE FROM account_sessions WHERE token_hash = ?').run(sha256(token));
  }

  list(limit = 200): Account[] {
    const rows = this.db.prepare('SELECT * FROM accounts ORDER BY created_at DESC LIMIT ?').all(limit) as unknown as AccountRow[];
    return rows.map(mapAccount);
  }

  setStatus(id: string, status: AccountStatus): Account | null {
    const row = this.findById(id);
    if (!row) return null;
    this.db.prepare('UPDATE accounts SET status = ?, updated_at = ? WHERE id = ?').run(status, Date.now(), id);
    if (status === 'disabled') {
      this.db.prepare('DELETE FROM account_sessions WHERE account_id = ?').run(id);
    }
    return mapAccount(this.findById(id)!);
  }

  listLoginLogs(limit = 200): LoginLog[] {
    const rows = this.db.prepare('SELECT * FROM login_logs ORDER BY created_at DESC LIMIT ?')
      .all(limit) as unknown as LoginLogRow[];
    return rows.map(mapLoginLog);
  }

  overview(): { total: number; active: number; disabled: number; todayNew: number; todayLogins: number } {
    const startOfDay = new Date();
    startOfDay.setHours(0, 0, 0, 0);
    const since = startOfDay.getTime();
    const accounts = this.db.prepare(`
      SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN status = 'active' THEN 1 ELSE 0 END) AS active,
        SUM(CASE WHEN status = 'disabled' THEN 1 ELSE 0 END) AS disabled,
        SUM(CASE WHEN created_at >= ? THEN 1 ELSE 0 END) AS today_new
      FROM accounts
    `).get(since) as { total: number; active: number | null; disabled: number | null; today_new: number | null };
    const logins = this.db.prepare(
      'SELECT COUNT(*) AS total FROM login_logs WHERE success = 1 AND created_at >= ?',
    ).get(since) as { total: number };
    return {
      total: accounts.total,
      active: accounts.active ?? 0,
      disabled: accounts.disabled ?? 0,
      todayNew: accounts.today_new ?? 0,
      todayLogins: logins.total,
    };
  }
}

