import { randomUUID } from 'node:crypto';
import type { DatabaseSync } from 'node:sqlite';
import type {
  AutomationSettings,
  Comment,
  CommentInput,
  Platform,
  Product,
  ProductInput,
  ProductUpdate,
  ReplyLog,
  ReplyLogInput,
  ReplyLogUpdate,
  SettingsUpdate,
} from './types.js';

interface ProductRow {
  id: string;
  name: string;
  category: string;
  description: string;
  selling_points: string;
  price: number;
  service_area: string;
  disclaimers: string;
  enabled: number;
  created_at: number;
  updated_at: number;
}

interface CommentRow {
  id: string;
  platform: Platform;
  room_id: string;
  user_id: string;
  nickname: string;
  content: string;
  timestamp: number;
  simulated: number;
  blocked: number;
  blocked_reason: string | null;
}

interface ReplyRow {
  id: string;
  comment_id: string | null;
  platform: Platform;
  room_id: string;
  user_id: string;
  source: ReplyLog['source'];
  text: string;
  status: ReplyLog['status'];
  reason: string | null;
  tts_status: ReplyLog['ttsStatus'];
  audio_url: string | null;
  simulated: number;
  created_at: number;
}

interface SettingsRow {
  enabled: number;
  auto_text_reply: number;
  auto_tts: number;
  semantic_enabled: number;
  blocked_words: string;
  sensitive_words: string;
  room_cooldown_seconds: number;
  user_cooldown_seconds: number;
  hourly_reply_limit: number;
  min_reply_length: number;
  max_reply_length: number;
  selected_product_id: string | null;
}

function mapProduct(row: ProductRow): Product {
  return {
    id: row.id,
    name: row.name,
    category: row.category,
    description: row.description,
    sellingPoints: JSON.parse(row.selling_points) as string[],
    price: row.price,
    serviceArea: row.service_area,
    disclaimers: JSON.parse(row.disclaimers) as string[],
    enabled: Boolean(row.enabled),
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

function mapComment(row: CommentRow): Comment {
  return {
    id: row.id,
    platform: row.platform,
    roomId: row.room_id,
    userId: row.user_id,
    nickname: row.nickname,
    content: row.content,
    timestamp: row.timestamp,
    simulated: Boolean(row.simulated),
    blocked: Boolean(row.blocked),
    blockedReason: row.blocked_reason,
  };
}

function mapReply(row: ReplyRow): ReplyLog {
  return {
    id: row.id,
    commentId: row.comment_id,
    platform: row.platform,
    roomId: row.room_id,
    userId: row.user_id,
    source: row.source,
    text: row.text,
    status: row.status,
    reason: row.reason,
    ttsStatus: row.tts_status,
    audioUrl: row.audio_url,
    simulated: Boolean(row.simulated),
    createdAt: row.created_at,
  };
}

export class ProductRepository {
  constructor(
    private readonly db: DatabaseSync,
    private readonly now: () => number = Date.now,
  ) {}

  create(input: ProductInput): Product {
    const id = randomUUID();
    const timestamp = this.now();
    this.db.prepare(`
      INSERT INTO products (
        id, name, category, description, selling_points, price,
        service_area, disclaimers, enabled, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      id, input.name, input.category, input.description,
      JSON.stringify(input.sellingPoints), input.price, input.serviceArea,
      JSON.stringify(input.disclaimers), input.enabled ? 1 : 0, timestamp, timestamp,
    );
    return this.getById(id)!;
  }

  getById(id: string): Product | null {
    const row = this.db.prepare('SELECT * FROM products WHERE id = ?').get(id) as ProductRow | undefined;
    return row ? mapProduct(row) : null;
  }

  list(): Product[] {
    const rows = this.db.prepare('SELECT * FROM products ORDER BY created_at DESC').all() as unknown as ProductRow[];
    return rows.map(mapProduct);
  }

  listEnabled(): Product[] {
    const rows = this.db.prepare('SELECT * FROM products WHERE enabled = 1 ORDER BY created_at DESC').all() as unknown as ProductRow[];
    return rows.map(mapProduct);
  }

  update(id: string, update: ProductUpdate): Product | null {
    const existing = this.getById(id);
    if (!existing) return null;
    const product = { ...existing, ...update, updatedAt: this.now() };
    this.db.prepare(`
      UPDATE products SET
        name = ?, category = ?, description = ?, selling_points = ?, price = ?,
        service_area = ?, disclaimers = ?, enabled = ?, updated_at = ?
      WHERE id = ?
    `).run(
      product.name, product.category, product.description,
      JSON.stringify(product.sellingPoints), product.price, product.serviceArea,
      JSON.stringify(product.disclaimers), product.enabled ? 1 : 0,
      product.updatedAt, id,
    );
    return this.getById(id);
  }

  delete(id: string): boolean {
    const result = this.db.prepare('DELETE FROM products WHERE id = ?').run(id);
    return Number(result.changes) > 0;
  }
}

export class CommentRepository {
  constructor(
    private readonly db: DatabaseSync,
    private readonly now: () => number = Date.now,
  ) {}

  create(input: CommentInput): Comment {
    const id = randomUUID();
    this.db.prepare(`
      INSERT INTO comments (
        id, platform, room_id, user_id, nickname, content,
        timestamp, simulated, blocked, blocked_reason
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, NULL)
    `).run(
      id, input.platform, input.roomId, input.userId, input.nickname,
      input.content, input.timestamp || this.now(), input.simulated ? 1 : 0,
    );
    return this.getById(id)!;
  }

  getById(id: string): Comment | null {
    const row = this.db.prepare('SELECT * FROM comments WHERE id = ?').get(id) as CommentRow | undefined;
    return row ? mapComment(row) : null;
  }

  list(limit = 100, roomId?: string): Comment[] {
    const rows = roomId
      ? this.db.prepare('SELECT * FROM comments WHERE room_id = ? ORDER BY timestamp DESC LIMIT ?').all(roomId, limit)
      : this.db.prepare('SELECT * FROM comments ORDER BY timestamp DESC LIMIT ?').all(limit);
    return (rows as unknown as CommentRow[]).map(mapComment);
  }

  markBlocked(id: string, reason: string): Comment | null {
    this.db.prepare('UPDATE comments SET blocked = 1, blocked_reason = ? WHERE id = ?').run(reason, id);
    return this.getById(id);
  }
}

export class ReplyRepository {
  constructor(
    private readonly db: DatabaseSync,
    private readonly now: () => number = Date.now,
  ) {}

  create(input: ReplyLogInput): ReplyLog {
    const id = randomUUID();
    this.db.prepare(`
      INSERT INTO reply_logs (
        id, comment_id, platform, room_id, user_id, source, text, status,
        reason, tts_status, audio_url, simulated, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      id, input.commentId, input.platform, input.roomId, input.userId,
      input.source, input.text, input.status, input.reason, input.ttsStatus,
      input.audioUrl, input.simulated ? 1 : 0, this.now(),
    );
    return this.getById(id)!;
  }

  getById(id: string): ReplyLog | null {
    const row = this.db.prepare('SELECT * FROM reply_logs WHERE id = ?').get(id) as ReplyRow | undefined;
    return row ? mapReply(row) : null;
  }

  list(limit = 100, commentId?: string): ReplyLog[] {
    const rows = commentId
      ? this.db.prepare('SELECT * FROM reply_logs WHERE comment_id = ? ORDER BY created_at DESC LIMIT ?').all(commentId, limit)
      : this.db.prepare('SELECT * FROM reply_logs ORDER BY created_at DESC LIMIT ?').all(limit);
    return (rows as unknown as ReplyRow[]).map(mapReply);
  }

  update(id: string, update: ReplyLogUpdate): ReplyLog | null {
    const existing = this.getById(id);
    if (!existing) return null;
    const updated = { ...existing, ...update };
    this.db.prepare(`
      UPDATE reply_logs SET status = ?, reason = ?, tts_status = ?, audio_url = ? WHERE id = ?
    `).run(updated.status, updated.reason, updated.ttsStatus, updated.audioUrl, id);
    return this.getById(id);
  }

  hasRecentRoomReply(platform: Platform, roomId: string, since: number): boolean {
    const row = this.db.prepare(`
      SELECT 1 AS found FROM reply_logs
      WHERE platform = ? AND room_id = ? AND status IN ('queued', 'sent') AND created_at >= ?
      LIMIT 1
    `).get(platform, roomId, since);
    return row !== undefined;
  }

  hasRecentUserReply(platform: Platform, roomId: string, userId: string, since: number): boolean {
    const row = this.db.prepare(`
      SELECT 1 AS found FROM reply_logs
      WHERE platform = ? AND room_id = ? AND user_id = ?
        AND status IN ('queued', 'sent') AND created_at >= ?
      LIMIT 1
    `).get(platform, roomId, userId, since);
    return row !== undefined;
  }

  countGeneratedSince(since: number): number {
    const row = this.db.prepare(`
      SELECT COUNT(*) AS count FROM reply_logs
      WHERE status IN ('queued', 'sent') AND created_at >= ?
    `).get(since) as { count: number };
    return Number(row.count);
  }
}

export class SettingsRepository {
  constructor(private readonly db: DatabaseSync) {}

  get(): AutomationSettings {
    const row = this.db.prepare('SELECT * FROM settings WHERE id = 1').get() as unknown as SettingsRow;
    return {
      enabled: Boolean(row.enabled),
      autoTextReply: Boolean(row.auto_text_reply),
      autoTTS: Boolean(row.auto_tts),
      semanticEnabled: Boolean(row.semantic_enabled),
      blockedWords: JSON.parse(row.blocked_words) as string[],
      sensitiveWords: JSON.parse(row.sensitive_words) as string[],
      roomCooldownSeconds: row.room_cooldown_seconds,
      userCooldownSeconds: row.user_cooldown_seconds,
      hourlyReplyLimit: row.hourly_reply_limit,
      minReplyLength: row.min_reply_length,
      maxReplyLength: row.max_reply_length,
      selectedProductId: row.selected_product_id,
    };
  }

  update(update: SettingsUpdate): AutomationSettings {
    const current = this.get();
    const settings = { ...current, ...update };
    this.db.prepare(`
      UPDATE settings SET
        enabled = ?, auto_text_reply = ?, auto_tts = ?, semantic_enabled = ?,
        blocked_words = ?, sensitive_words = ?, room_cooldown_seconds = ?,
        user_cooldown_seconds = ?, hourly_reply_limit = ?, min_reply_length = ?,
        max_reply_length = ?, selected_product_id = ?
      WHERE id = 1
    `).run(
      settings.enabled ? 1 : 0,
      settings.autoTextReply ? 1 : 0,
      settings.autoTTS ? 1 : 0,
      settings.semanticEnabled ? 1 : 0,
      JSON.stringify(settings.blockedWords),
      JSON.stringify(settings.sensitiveWords),
      settings.roomCooldownSeconds,
      settings.userCooldownSeconds,
      settings.hourlyReplyLimit,
      settings.minReplyLength,
      settings.maxReplyLength,
      settings.selectedProductId,
    );
    return this.get();
  }
}
