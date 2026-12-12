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
  `);
  return db;
}
