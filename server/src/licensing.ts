import { createHash, randomBytes, randomInt, randomUUID } from 'node:crypto';
import type { DatabaseSync } from 'node:sqlite';
import { AppError } from './errors.js';

/** 设备多久没心跳算离线 */
export const DEVICE_ONLINE_WINDOW_MS = 5 * 60 * 1000;
/** 激活令牌有效期，过期后 App 可用本地保存的密钥重新激活 */
const SESSION_TTL_MS = 30 * 24 * 60 * 60 * 1000;
const KEY_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

export type LicenseStatus = 'active' | 'disabled';
export type DeviceStatus = 'active' | 'blocked';

export interface License {
  id: string;
  keyPrefix: string;
  maskedKey: string;
  plainKey: string | null;
  plan: string;
  note: string | null;
  maxDevices: number;
  status: LicenseStatus;
  expiresAt: number | null;
  createdAt: number;
  updatedAt: number;
  deviceCount: number;
  activeDeviceCount: number;
}

export interface LicenseDevice {
  id: string;
  licenseId: string;
  maskedKey: string;
  deviceId: string;
  deviceModel: string;
  osVersion: string;
  appVersion: string;
  status: DeviceStatus;
  firstSeenAt: number;
  lastSeenAt: number;
  online: boolean;
}

export interface LicenseActivation {
  token: string;
  tokenExpiresAt: number;
  license: License;
  device: {
    id: string;
    deviceId: string;
    deviceModel: string;
    osVersion: string;
    appVersion: string;
    firstSeenAt: number;
    lastSeenAt: number;
  };
}

export interface LicenseCreateInput {
  plan: string;
  note: string | null;
  maxDevices: number;
  expiresAt: number | null;
}

export interface LicenseUpdateInput {
  plan?: string;
  note?: string | null;
  maxDevices?: number;
  expiresAt?: number | null;
  status?: LicenseStatus;
}

export interface LicensingSettings {
  publicUrl: string;
  masterKey: string;
}

export interface PairingCode {
  code: string;
  licenseId: string;
  maskedKey: string;
  createdAt: number;
  expiresAt: number;
  usedAt: number | null;
}

interface LicenseRow {
  id: string;
  key_hash: string;
  key_prefix: string;
  masked_key: string;
  plain_key: string | null;
  plan: string;
  note: string | null;
  max_devices: number;
  status: LicenseStatus;
  expires_at: number | null;
  created_at: number;
  updated_at: number;
  device_count?: number;
  active_device_count?: number;
}

interface DeviceRow {
  id: string;
  license_id: string;
  masked_key: string;
  device_id: string;
  device_model: string;
  os_version: string;
  app_version: string;
  status: DeviceStatus;
  first_seen_at: number;
  last_seen_at: number;
}

interface SessionRow {
  token_hash: string;
  license_id: string;
  device_row_id: string;
  created_at: number;
  expires_at: number;
}

function sha256(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

function normalizeKey(raw: string): string {
  return raw.replace(/[^A-Za-z0-9]/g, '').toUpperCase();
}

function randomKeyBody(): string {
  const bytes = randomBytes(16);
  let body = '';
  for (let index = 0; index < 16; index += 1) {
    body += KEY_ALPHABET[bytes[index] % KEY_ALPHABET.length];
  }
  return body;
}

/** 生成形如 QXZB-7K3M-9QP2-XR4T-W8YZ 的密钥 */
export function generateLicenseKey(): string {
  const body = randomKeyBody();
  return `QXZB-${body.slice(0, 4)}-${body.slice(4, 8)}-${body.slice(8, 12)}-${body.slice(12, 16)}`;
}

function maskedKeyOf(plain: string): string {
  const parts = plain.split('-');
  return `${parts[0]}-${parts[1]}-****-****-****`;
}

function keyPrefixOf(plain: string): string {
  return `${plain.split('-')[0]}-${plain.split('-')[1]}`;
}

function mapLicense(row: LicenseRow): License {
  return {
    id: row.id,
    keyPrefix: row.key_prefix,
    maskedKey: row.masked_key,
    plainKey: row.plain_key ?? null,
    plan: row.plan,
    note: row.note,
    maxDevices: row.max_devices,
    status: row.status,
    expiresAt: row.expires_at,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    deviceCount: row.device_count ?? 0,
    activeDeviceCount: row.active_device_count ?? 0,
  };
}

function mapDevice(row: DeviceRow, now = Date.now()): LicenseDevice {
  return {
    id: row.id,
    licenseId: row.license_id,
    maskedKey: row.masked_key,
    deviceId: row.device_id,
    deviceModel: row.device_model,
    osVersion: row.os_version,
    appVersion: row.app_version,
    status: row.status,
    firstSeenAt: row.first_seen_at,
    lastSeenAt: row.last_seen_at,
    online: now - row.last_seen_at <= DEVICE_ONLINE_WINDOW_MS && row.status === 'active',
  };
}

function licenseFailure(code: string, statusCode: number, message: string): never {
  throw new AppError(statusCode, code, message);
}

export interface LicenseHooks {
  /** 新设备首次绑定成功时回调，用于电脑端提醒 */
  onNewDevice?: (info: {
    deviceModel: string;
    osVersion: string;
    appVersion: string;
    maskedKey: string;
  }) => void;
}

export class LicenseStore {
  constructor(
    private readonly db: DatabaseSync,
    defaults: LicensingSettings = { publicUrl: '', masterKey: 'awa520ill' },
    private readonly hooks: LicenseHooks = {},
  ) {
    const now = Date.now();
    const insert = this.db.prepare(
      'INSERT OR IGNORE INTO app_settings (key, value, updated_at) VALUES (?, ?, ?)',
    );
    insert.run('publicUrl', defaults.publicUrl, now);
    insert.run('masterKey', defaults.masterKey, now);
  }

  getSettings(): LicensingSettings {
    const rows = this.db.prepare("SELECT key, value FROM app_settings WHERE key IN ('publicUrl', 'masterKey')")
      .all() as Array<{ key: string; value: string }>;
    const values = Object.fromEntries(rows.map((row) => [row.key, row.value]));
    return { publicUrl: values.publicUrl || '', masterKey: values.masterKey || 'awa520ill' };
  }

  updateSettings(patch: Partial<LicensingSettings>): LicensingSettings {
    const current = this.getSettings();
    const next = {
      publicUrl: patch.publicUrl === undefined ? current.publicUrl : patch.publicUrl.trim().replace(/\/+$/, ''),
      masterKey: patch.masterKey === undefined ? current.masterKey : patch.masterKey.trim(),
    };
    if (next.masterKey.length < 6 || next.masterKey.length > 64) {
      licenseFailure('INVALID_MASTER_KEY', 400, '万能密码需要 6 到 64 个字符');
    }
    if (next.publicUrl) {
      let url: URL;
      try {
        url = new URL(next.publicUrl);
      } catch {
        throw new AppError(400, 'INVALID_PUBLIC_URL', '公网地址需以 http:// 或 https:// 开头');
      }
      if ((url.protocol !== 'https:' && url.protocol !== 'http:') || url.pathname !== '/' || url.search || url.hash) {
        throw new AppError(400, 'INVALID_PUBLIC_URL', '公网地址只填写协议、域名和可选端口，不要带路径');
      }
    }
    const now = Date.now();
    const save = this.db.prepare(`
      INSERT INTO app_settings (key, value, updated_at) VALUES (?, ?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
    `);
    save.run('publicUrl', next.publicUrl, now);
    save.run('masterKey', next.masterKey, now);
    return next;
  }

  private selectLicense(id: string): LicenseRow | undefined {
    return this.db.prepare(`
      SELECT l.*,
        (SELECT COUNT(*) FROM devices d WHERE d.license_id = l.id) AS device_count,
        (SELECT COUNT(*) FROM devices d WHERE d.license_id = l.id AND d.status = 'active') AS active_device_count
      FROM licenses l WHERE l.id = ?
    `).get(id) as LicenseRow | undefined;
  }

  private findByKey(plain: string): LicenseRow | undefined {
    return this.db.prepare(`
      SELECT l.*,
        (SELECT COUNT(*) FROM devices d WHERE d.license_id = l.id) AS device_count,
        (SELECT COUNT(*) FROM devices d WHERE d.license_id = l.id AND d.status = 'active') AS active_device_count
      FROM licenses l WHERE l.key_hash = ?
    `).get(sha256(normalizeKey(plain))) as LicenseRow | undefined;
  }

  create(input: LicenseCreateInput): { license: License; key: string } {
    let plain = generateLicenseKey();
    while (this.db.prepare('SELECT 1 FROM licenses WHERE key_hash = ?').get(sha256(normalizeKey(plain)))) {
      plain = generateLicenseKey();
    }
    const now = Date.now();
    const id = randomUUID();
    this.db.prepare(`
      INSERT INTO licenses (
        id, key_hash, key_prefix, masked_key, plain_key, plan, note,
        max_devices, status, expires_at, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?, ?)
    `).run(
      id,
      sha256(normalizeKey(plain)),
      keyPrefixOf(plain),
      maskedKeyOf(plain),
      plain,
      input.plan,
      input.note,
      input.maxDevices,
      input.expiresAt,
      now,
      now,
    );
    return { license: mapLicense(this.selectLicense(id)!), key: plain };
  }

  list(): License[] {
    const rows = this.db.prepare(`
      SELECT l.*,
        (SELECT COUNT(*) FROM devices d WHERE d.license_id = l.id) AS device_count,
        (SELECT COUNT(*) FROM devices d WHERE d.license_id = l.id AND d.status = 'active') AS active_device_count
      FROM licenses l ORDER BY l.created_at DESC
    `).all() as unknown as LicenseRow[];
    return rows.map(mapLicense);
  }

  get(id: string): License | null {
    const row = this.selectLicense(id);
    return row ? mapLicense(row) : null;
  }

  update(id: string, patch: LicenseUpdateInput): License | null {
    const existing = this.selectLicense(id);
    if (!existing) return null;
    const next = {
      plan: patch.plan ?? existing.plan,
      note: patch.note === undefined ? existing.note : patch.note,
      maxDevices: patch.maxDevices ?? existing.max_devices,
      expiresAt: patch.expiresAt === undefined ? existing.expires_at : patch.expiresAt,
      status: patch.status ?? existing.status,
    };
    this.db.prepare(`
      UPDATE licenses
      SET plan = ?, note = ?, max_devices = ?, expires_at = ?, status = ?, updated_at = ?
      WHERE id = ?
    `).run(next.plan, next.note, next.maxDevices, next.expiresAt, next.status, Date.now(), id);
    return mapLicense(this.selectLicense(id)!);
  }

  remove(id: string): boolean {
    return this.db.prepare('DELETE FROM licenses WHERE id = ?').run(id).changes > 0;
  }

  private ensureMasterLicense(masterKey: string): LicenseRow {
    const id = 'master';
    const existing = this.selectLicense(id);
    const now = Date.now();
    if (!existing) {
      this.db.prepare(`
        INSERT INTO licenses (
          id, key_hash, key_prefix, masked_key, plain_key, plan, note,
          max_devices, status, expires_at, created_at, updated_at
        ) VALUES (?, ?, 'MASTER', '万能密码专用', NULL, '管理员授权', '由万能密码自动创建，不占用普通密钥', 1000000, 'active', NULL, ?, ?)
      `).run(id, sha256(normalizeKey(masterKey)), now, now);
    } else if (existing.key_hash !== sha256(normalizeKey(masterKey))) {
      this.db.prepare('UPDATE licenses SET key_hash = ?, status = \'active\', updated_at = ? WHERE id = ?')
        .run(sha256(normalizeKey(masterKey)), now, id);
    }
    return this.selectLicense(id)!;
  }

  /** App 首次输入密钥：校验状态、到期、设备数量后绑定设备并发放令牌 */
  activate(input: {
    key: string;
    deviceId: string;
    deviceModel: string;
    osVersion: string;
    appVersion: string;
  }): LicenseActivation {
    const masterKey = this.getSettings().masterKey;
    const isMaster = normalizeKey(input.key) === normalizeKey(masterKey);
    const row = isMaster ? this.ensureMasterLicense(masterKey) : this.findByKey(input.key);
    // 万能授权只能通过当前设置的密码进入，历史哈希绝不能当作普通密钥使用
    if (!row || (!isMaster && row.id === 'master')) {
      licenseFailure('LICENSE_INVALID', 403, '密钥不存在，请检查后重新输入');
    }
    return this.activateRow(row, input);
  }

  private activateRow(row: LicenseRow, input: {
    deviceId: string;
    deviceModel: string;
    osVersion: string;
    appVersion: string;
  }): LicenseActivation {
    if (row.status !== 'active') licenseFailure('LICENSE_DISABLED', 403, '该密钥已被停用，请联系管理员');
    if (row.expires_at !== null && row.expires_at < Date.now()) {
      licenseFailure('LICENSE_EXPIRED', 403, '该密钥已到期，请联系管理员续期');
    }

    const now = Date.now();
    let device = this.db.prepare(
      'SELECT * FROM devices WHERE license_id = ? AND device_id = ?',
    ).get(row.id, input.deviceId) as unknown as DeviceRow | undefined;

    if (device && device.status === 'blocked') {
      licenseFailure('DEVICE_BLOCKED', 403, '该设备已被管理员封禁');
    }

    if (!device) {
      const count = this.db.prepare(
        "SELECT COUNT(*) AS total FROM devices WHERE license_id = ? AND status = 'active'",
      ).get(row.id) as { total: number };
      if (row.id !== 'master' && count.total >= row.max_devices) {
        licenseFailure('DEVICE_LIMIT_REACHED', 403, `该密钥最多绑定 ${row.max_devices} 台设备，已达上限`);
      }
      const deviceRowId = randomUUID();
      this.db.prepare(`
        INSERT INTO devices (
          id, license_id, device_id, device_model, os_version, app_version,
          status, first_seen_at, last_seen_at
        ) VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?)
      `).run(deviceRowId, row.id, input.deviceId, input.deviceModel, input.osVersion, input.appVersion, now, now);
      device = this.db.prepare('SELECT * FROM devices WHERE id = ?').get(deviceRowId) as unknown as DeviceRow;
      try {
        this.hooks.onNewDevice?.({
          deviceModel: input.deviceModel,
          osVersion: input.osVersion,
          appVersion: input.appVersion,
          maskedKey: row.masked_key,
        });
      } catch {
        // 提醒失败不能影响激活结果
      }
    } else {
      this.db.prepare(`
        UPDATE devices
        SET device_model = ?, os_version = ?, app_version = ?, last_seen_at = ?
        WHERE id = ?
      `).run(input.deviceModel, input.osVersion, input.appVersion, now, device.id);
      device = this.db.prepare('SELECT * FROM devices WHERE id = ?').get(device.id) as unknown as DeviceRow;
    }

    const token = randomBytes(24).toString('hex');
    const tokenExpiresAt = now + SESSION_TTL_MS;
    this.db.prepare(`
      INSERT INTO license_sessions (token_hash, license_id, device_row_id, created_at, expires_at)
      VALUES (?, ?, ?, ?, ?)
    `).run(sha256(token), row.id, device.id, now, tokenExpiresAt);

    return {
      token,
      tokenExpiresAt,
      license: mapLicense(this.selectLicense(row.id)!),
      device: {
        id: device.id,
        deviceId: device.device_id,
        deviceModel: device.device_model,
        osVersion: device.os_version,
        appVersion: device.app_version,
        firstSeenAt: device.first_seen_at,
        lastSeenAt: device.last_seen_at,
      },
    };
  }

  createPairingCode(licenseId: string): PairingCode {
    const license = this.selectLicense(licenseId);
    if (!license || license.id === 'master') {
      throw new AppError(404, 'LICENSE_NOT_FOUND', '请选择一个普通授权密钥');
    }
    const now = Date.now();
    this.db.prepare('DELETE FROM pairing_codes WHERE expires_at < ?').run(now - 24 * 60 * 60 * 1000);
    let code = '';
    do {
      code = String(randomInt(0, 1_000_000)).padStart(6, '0');
    } while (this.db.prepare('SELECT 1 FROM pairing_codes WHERE code = ?').get(code));
    const expiresAt = now + 5 * 60 * 1000;
    this.db.prepare(
      'INSERT INTO pairing_codes (code, license_id, created_at, expires_at, used_at) VALUES (?, ?, ?, ?, NULL)',
    ).run(code, licenseId, now, expiresAt);
    return { code, licenseId, maskedKey: license.masked_key, createdAt: now, expiresAt, usedAt: null };
  }

  listPairingCodes(): PairingCode[] {
    const rows = this.db.prepare(`
      SELECT p.*, l.masked_key FROM pairing_codes p
      JOIN licenses l ON l.id = p.license_id
      ORDER BY p.created_at DESC LIMIT 20
    `).all() as Array<{
      code: string;
      license_id: string;
      masked_key: string;
      created_at: number;
      expires_at: number;
      used_at: number | null;
    }>;
    return rows.map((row) => ({
      code: row.code,
      licenseId: row.license_id,
      maskedKey: row.masked_key,
      createdAt: row.created_at,
      expiresAt: row.expires_at,
      usedAt: row.used_at,
    }));
  }

  activateWithPairCode(input: {
    code: string;
    deviceId: string;
    deviceModel: string;
    osVersion: string;
    appVersion: string;
  }): LicenseActivation {
    const pair = this.db.prepare('SELECT * FROM pairing_codes WHERE code = ?')
      .get(input.code) as { code: string; license_id: string; expires_at: number; used_at: number | null } | undefined;
    if (!pair) licenseFailure('PAIR_CODE_INVALID', 403, '短码无效或已过期，请在电脑后台重新生成');
    // 已使用的短码只允许原设备在令牌过期后自助续期，不能绑定另一台手机
    if (pair.used_at !== null) {
      const originalDevice = this.db.prepare(
        'SELECT 1 FROM devices WHERE license_id = ? AND device_id = ?',
      ).get(pair.license_id, input.deviceId);
      if (!originalDevice) licenseFailure('PAIR_CODE_INVALID', 403, '该短码已使用，不能用于其他设备');
    } else if (pair.expires_at < Date.now()) {
      licenseFailure('PAIR_CODE_INVALID', 403, '短码无效或已过期，请在电脑后台重新生成');
    }
    const license = this.selectLicense(pair.license_id);
    if (!license) licenseFailure('LICENSE_INVALID', 403, '短码对应的密钥不存在');
    const result = this.activateRow(license, input);
    if (pair.used_at === null) {
      this.db.prepare('UPDATE pairing_codes SET used_at = ? WHERE code = ?').run(Date.now(), input.code);
    }
    return result;
  }

  /** App 启动 / 定时心跳：管理员停用后立刻返回失败，App 据此锁死界面 */
  heartbeat(token: string): { license: License; device: LicenseDevice } {
    const session = this.db.prepare('SELECT * FROM license_sessions WHERE token_hash = ?')
      .get(sha256(token)) as SessionRow | undefined;
    if (!session) licenseFailure('LICENSE_SESSION_INVALID', 401, '授权令牌无效，请重新输入密钥');
    if (session.expires_at < Date.now()) {
      this.db.prepare('DELETE FROM license_sessions WHERE token_hash = ?').run(session.token_hash);
      licenseFailure('LICENSE_SESSION_EXPIRED', 401, '授权令牌已过期，请重新输入密钥');
    }
    const license = this.selectLicense(session.license_id);
    if (!license) licenseFailure('LICENSE_SESSION_INVALID', 401, '授权记录不存在，请重新输入密钥');
    if (license.status !== 'active') licenseFailure('LICENSE_DISABLED', 403, '该密钥已被停用，请联系管理员');
    if (license.expires_at !== null && license.expires_at < Date.now()) {
      licenseFailure('LICENSE_EXPIRED', 403, '该密钥已到期，请联系管理员续期');
    }
    const deviceRow = this.db.prepare('SELECT * FROM devices WHERE id = ?')
      .get(session.device_row_id) as unknown as DeviceRow | undefined;
    if (!deviceRow) licenseFailure('LICENSE_SESSION_INVALID', 401, '授权设备不存在，请重新输入密钥');
    if (deviceRow.status === 'blocked') licenseFailure('DEVICE_BLOCKED', 403, '该设备已被管理员封禁');

    const now = Date.now();
    this.db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?').run(now, deviceRow.id);
    deviceRow.last_seen_at = now;
    return { license: mapLicense(this.selectLicense(license.id)!), device: mapDevice(deviceRow, now) };
  }

  listDevices(licenseId?: string): LicenseDevice[] {
    const base = `
      SELECT d.*, l.masked_key AS masked_key
      FROM devices d JOIN licenses l ON l.id = d.license_id
    `;
    const rows = licenseId
      ? this.db.prepare(`${base} WHERE d.license_id = ? ORDER BY d.last_seen_at DESC`).all(licenseId)
      : this.db.prepare(`${base} ORDER BY d.last_seen_at DESC`).all();
    const now = Date.now();
    return (rows as unknown as DeviceRow[]).map((row) => mapDevice(row, now));
  }

  setDeviceStatus(id: string, status: DeviceStatus): LicenseDevice | null {
    const row = this.db.prepare(
      'SELECT d.*, l.masked_key AS masked_key FROM devices d JOIN licenses l ON l.id = d.license_id WHERE d.id = ?',
    ).get(id) as unknown as DeviceRow | undefined;
    if (!row) return null;
    this.db.prepare('UPDATE devices SET status = ? WHERE id = ?').run(status, id);
    if (status === 'blocked') {
      this.db.prepare('DELETE FROM license_sessions WHERE device_row_id = ?').run(id);
    }
    return mapDevice({ ...row, status });
  }

  removeDevice(id: string): boolean {
    return this.db.prepare('DELETE FROM devices WHERE id = ?').run(id).changes > 0;
  }

  overview(): {
    total: number;
    active: number;
    disabled: number;
    expiringSoon: number;
    devices: number;
    onlineDevices: number;
    blockedDevices: number;
  } {
    const now = Date.now();
    const licenses = this.db.prepare(`
      SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN status = 'active' THEN 1 ELSE 0 END) AS active,
        SUM(CASE WHEN status = 'disabled' THEN 1 ELSE 0 END) AS disabled,
        SUM(CASE WHEN status = 'active' AND expires_at IS NOT NULL AND expires_at BETWEEN ? AND ? THEN 1 ELSE 0 END) AS expiring_soon
      FROM licenses
    `).get(now, now + 7 * 24 * 60 * 60 * 1000) as {
      total: number;
      active: number | null;
      disabled: number | null;
      expiring_soon: number | null;
    };
    const devices = this.db.prepare(`
      SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN status = 'active' AND last_seen_at >= ? THEN 1 ELSE 0 END) AS online,
        SUM(CASE WHEN status = 'blocked' THEN 1 ELSE 0 END) AS blocked
      FROM devices
    `).get(now - DEVICE_ONLINE_WINDOW_MS) as {
      total: number;
      online: number | null;
      blocked: number | null;
    };
    return {
      total: licenses.total,
      active: licenses.active ?? 0,
      disabled: licenses.disabled ?? 0,
      expiringSoon: licenses.expiring_soon ?? 0,
      devices: devices.total,
      onlineDevices: devices.online ?? 0,
      blockedDevices: devices.blocked ?? 0,
    };
  }
}

