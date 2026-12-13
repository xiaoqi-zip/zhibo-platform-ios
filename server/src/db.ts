import { mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import type { DatabaseSync as SqliteDatabase } from 'node:sqlite';

const { DatabaseSync } = process.getBuiltinModule('node:sqlite') as typeof import('node:sqlite');

export function createDatabase(path: string): SqliteDatabase {
  if (path !== ':memory:') {
    mkdirSync(dirname(resolve(path)), { recursive: true });
  }
  const db = new DatabaseSync(path);
  db.exec('PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;');
  if (path !== ':memory:') {
    db.exec('PRAGMA journal_mode = WAL;');
  }
  db.exec(`
    CREATE TABLE IF NOT EXISTS products (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      category TEXT NOT NULL,
      description TEXT NOT NULL,
      selling_points TEXT NOT NULL,
      price REAL NOT NULL,
      service_area TEXT NOT NULL,
      disclaimers TEXT NOT NULL,
      enabled INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS comments (
      id TEXT PRIMARY KEY,
      platform TEXT NOT NULL CHECK(platform IN ('custom', 'douyin', 'kuaishou', 'wechat', 'bilibili')),
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      nickname TEXT NOT NULL,
      content TEXT NOT NULL,
      timestamp INTEGER NOT NULL,
      simulated INTEGER NOT NULL,
      blocked INTEGER NOT NULL DEFAULT 0,
      blocked_reason TEXT
    );

    CREATE TABLE IF NOT EXISTS reply_logs (
      id TEXT PRIMARY KEY,
      comment_id TEXT REFERENCES comments(id) ON DELETE SET NULL,
      platform TEXT NOT NULL,
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      source TEXT NOT NULL CHECK(source IN ('automatic', 'retry', 'manual')),
      text TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('queued', 'sent', 'blocked', 'failed', 'skipped')),
      reason TEXT,
      tts_status TEXT NOT NULL CHECK(tts_status IN ('not_requested', 'success', 'failed')),
      audio_url TEXT,
      simulated INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS settings (
      id INTEGER PRIMARY KEY CHECK(id = 1),
      enabled INTEGER NOT NULL,
      auto_text_reply INTEGER NOT NULL,
      auto_tts INTEGER NOT NULL,
      semantic_enabled INTEGER NOT NULL,
      blocked_words TEXT NOT NULL,
      sensitive_words TEXT NOT NULL,
      room_cooldown_seconds INTEGER NOT NULL,
      user_cooldown_seconds INTEGER NOT NULL,
      hourly_reply_limit INTEGER NOT NULL,
      min_reply_length INTEGER NOT NULL,
      max_reply_length INTEGER NOT NULL,
      selected_product_id TEXT
    );

    INSERT OR IGNORE INTO settings (
      id, enabled, auto_text_reply, auto_tts, semantic_enabled,
      blocked_words, sensitive_words, room_cooldown_seconds,
      user_cooldown_seconds, hourly_reply_limit, min_reply_length,
      max_reply_length, selected_product_id
    ) VALUES (1, 0, 1, 0, 1, '[]', '[]', 10, 30, 60, 1, 120, NULL);

    CREATE INDEX IF NOT EXISTS idx_comments_room_timestamp
      ON comments(room_id, timestamp);
    CREATE INDEX IF NOT EXISTS idx_replies_room_created
      ON reply_logs(platform, room_id, status, created_at);
    CREATE INDEX IF NOT EXISTS idx_replies_user_created
      ON reply_logs(platform, room_id, user_id, status, created_at);
    CREATE INDEX IF NOT EXISTS idx_replies_created
      ON reply_logs(status, created_at);

    -- 授权密钥：本机后台可随时查看明文，哈希用于激活校验
    CREATE TABLE IF NOT EXISTS licenses (
      id TEXT PRIMARY KEY,
      key_hash TEXT NOT NULL UNIQUE,
      key_prefix TEXT NOT NULL,
      masked_key TEXT NOT NULL,
      plain_key TEXT,
      plan TEXT NOT NULL,
      note TEXT,
      max_devices INTEGER NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('active', 'disabled')),
      expires_at INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );

    -- 授权绑定的设备（一个密钥可绑定多台手机）
    CREATE TABLE IF NOT EXISTS devices (
      id TEXT PRIMARY KEY,
      license_id TEXT NOT NULL REFERENCES licenses(id) ON DELETE CASCADE,
      device_id TEXT NOT NULL,
      device_model TEXT NOT NULL,
      os_version TEXT NOT NULL,
      app_version TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('active', 'blocked')),
      first_seen_at INTEGER NOT NULL,
      last_seen_at INTEGER NOT NULL,
      UNIQUE(license_id, device_id)
    );

    -- App 激活后拿到的校验令牌，用于心跳
    CREATE TABLE IF NOT EXISTS license_sessions (
      token_hash TEXT PRIMARY KEY,
      license_id TEXT NOT NULL REFERENCES licenses(id) ON DELETE CASCADE,
      device_row_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL
    );

    -- 终端用户账号（手机号 / 账号密码 / 微信 / QQ 预留）
    CREATE TABLE IF NOT EXISTS accounts (
      id TEXT PRIMARY KEY,
      username TEXT UNIQUE,
      phone TEXT UNIQUE,
      password_hash TEXT,
      nickname TEXT NOT NULL,
      avatar_url TEXT,
      wechat_openid TEXT UNIQUE,
      qq_openid TEXT UNIQUE,
      status TEXT NOT NULL CHECK(status IN ('active', 'disabled')),
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS account_sessions (
      token_hash TEXT PRIMARY KEY,
      account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS login_logs (
      id TEXT PRIMARY KEY,
      account_id TEXT,
      kind TEXT NOT NULL,
      identifier TEXT,
      ip TEXT,
      device_info TEXT,
      success INTEGER NOT NULL,
      reason TEXT,
      created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sms_codes (
      phone TEXT PRIMARY KEY,
      code_hash TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      sent_at INTEGER NOT NULL
    );

    -- 管理后台账号（只在本机使用，密码仅存哈希）
    CREATE TABLE IF NOT EXISTS admin_users (
      id TEXT PRIMARY KEY,
      username TEXT NOT NULL UNIQUE,
      password_hash TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS admin_sessions (
      token_hash TEXT PRIMARY KEY,
      admin_id TEXT NOT NULL REFERENCES admin_users(id) ON DELETE CASCADE,
      ip TEXT,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS admin_audit_logs (
      id TEXT PRIMARY KEY,
      admin_id TEXT,
      action TEXT NOT NULL,
      target TEXT,
      detail TEXT,
      ip TEXT,
      created_at INTEGER NOT NULL
    );

    -- 后台可修改的激活配置（公网地址、万能密码）
    CREATE TABLE IF NOT EXISTS app_settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    );

    -- 6 位短码：5 分钟内可把指定密钥发放给一台新设备
    CREATE TABLE IF NOT EXISTS pairing_codes (
      code TEXT PRIMARY KEY,
      license_id TEXT NOT NULL REFERENCES licenses(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL,
      used_at INTEGER
    );

    CREATE INDEX IF NOT EXISTS idx_devices_license
      ON devices(license_id, status);
    CREATE INDEX IF NOT EXISTS idx_devices_last_seen
      ON devices(last_seen_at);
    CREATE INDEX IF NOT EXISTS idx_login_logs_created
      ON login_logs(created_at);
    CREATE INDEX IF NOT EXISTS idx_audit_created
      ON admin_audit_logs(created_at);
    CREATE INDEX IF NOT EXISTS idx_pairing_expires
      ON pairing_codes(expires_at, used_at);
  `);

  // 兼容 v1.11 已存在的数据库；旧密钥只有哈希，无法逆向恢复明文
  const licenseColumns = db.prepare('PRAGMA table_info(licenses)').all() as Array<{ name: string }>;
  if (!licenseColumns.some((column) => column.name === 'plain_key')) {
    db.exec('ALTER TABLE licenses ADD COLUMN plain_key TEXT');
  }
  return db;
}
