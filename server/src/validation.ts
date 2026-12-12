import { AppError } from './errors.js';
import { PLATFORMS } from './types.js';
import type {
  AutomationSettings,
  CommentInput,
  Platform,
  ProductInput,
  ProductUpdate,
  SettingsUpdate,
} from './types.js';

function fail(message: string): never {
  throw new AppError(400, 'INVALID_REQUEST', message);
}

function bodyObject(body: unknown): Record<string, unknown> {
  if (!body || typeof body !== 'object' || Array.isArray(body)) fail('请求体必须是 JSON 对象');
  return body as Record<string, unknown>;
}

function text(value: unknown, name: string, maxLength: number, allowEmpty = false): string {
  if (typeof value !== 'string') fail(`${name} 必须是字符串`);
  const trimmed = value.trim();
  if (!allowEmpty && !trimmed) fail(`${name} 不能为空`);
  if (Array.from(trimmed).length > maxLength) fail(`${name} 不能超过 ${maxLength} 个字符`);
  return trimmed;
}

function boolean(value: unknown, name: string): boolean {
  if (typeof value !== 'boolean') fail(`${name} 必须是布尔值`);
  return value;
}

function number(value: unknown, name: string, min: number, max: number, integer = false): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) fail(`${name} 必须是有效数字`);
  if (integer && !Number.isInteger(value)) fail(`${name} 必须是整数`);
  if (value < min || value > max) fail(`${name} 必须在 ${min} 到 ${max} 之间`);
  return value;
}

function stringList(value: unknown, name: string, maxItems: number, maxLength: number): string[] {
  if (!Array.isArray(value) || value.length > maxItems) fail(`${name} 必须是最多 ${maxItems} 项的数组`);
  return value.map((item) => text(item, `${name} 数组项`, maxLength));
}

export function platformParam(value: unknown): Platform {
  if (typeof value !== 'string' || !PLATFORMS.includes(value as Platform)) fail('不支持的平台');
  return value as Platform;
}

export function parseProductInput(body: unknown): ProductInput {
  const value = bodyObject(body);
  return {
    name: text(value.name, 'name', 100),
    category: text(value.category, 'category', 100),
    description: text(value.description, 'description', 2000, true),
    sellingPoints: value.sellingPoints === undefined ? [] : stringList(value.sellingPoints, 'sellingPoints', 50, 200),
    price: number(value.price, 'price', 0, 100_000_000),
    serviceArea: text(value.serviceArea, 'serviceArea', 500, true),
    disclaimers: value.disclaimers === undefined ? [] : stringList(value.disclaimers, 'disclaimers', 50, 500),
    enabled: value.enabled === undefined ? true : boolean(value.enabled, 'enabled'),
  };
}

export function parseProductUpdate(body: unknown): ProductUpdate {
  const value = bodyObject(body);
  if (Object.keys(value).length === 0) fail('至少需要提供一个待更新字段');
  const update: ProductUpdate = {};
  if ('name' in value) update.name = text(value.name, 'name', 100);
  if ('category' in value) update.category = text(value.category, 'category', 100);
  if ('description' in value) update.description = text(value.description, 'description', 2000, true);
  if ('sellingPoints' in value) update.sellingPoints = stringList(value.sellingPoints, 'sellingPoints', 50, 200);
  if ('price' in value) update.price = number(value.price, 'price', 0, 100_000_000);
  if ('serviceArea' in value) update.serviceArea = text(value.serviceArea, 'serviceArea', 500, true);
  if ('disclaimers' in value) update.disclaimers = stringList(value.disclaimers, 'disclaimers', 50, 500);
  if ('enabled' in value) update.enabled = boolean(value.enabled, 'enabled');
  if (Object.keys(update).length === 0) fail('没有可更新的产品字段');
  return update;
}

export function parseSettingsUpdate(body: unknown): SettingsUpdate {
  const value = bodyObject(body);
  const update: SettingsUpdate = {};
  const booleans: Array<keyof Pick<AutomationSettings, 'enabled' | 'autoTextReply' | 'autoTTS' | 'semanticEnabled'>> = [
    'enabled', 'autoTextReply', 'autoTTS', 'semanticEnabled',
  ];
  for (const key of booleans) {
    if (key in value) update[key] = boolean(value[key], key);
  }
  if ('blockedWords' in value) update.blockedWords = stringList(value.blockedWords, 'blockedWords', 200, 100);
  if ('sensitiveWords' in value) update.sensitiveWords = stringList(value.sensitiveWords, 'sensitiveWords', 200, 100);
  if ('roomCooldownSeconds' in value) update.roomCooldownSeconds = number(value.roomCooldownSeconds, 'roomCooldownSeconds', 0, 86400, true);
  if ('userCooldownSeconds' in value) update.userCooldownSeconds = number(value.userCooldownSeconds, 'userCooldownSeconds', 0, 86400, true);
  if ('hourlyReplyLimit' in value) update.hourlyReplyLimit = number(value.hourlyReplyLimit, 'hourlyReplyLimit', 1, 10000, true);
  if ('minReplyLength' in value) update.minReplyLength = number(value.minReplyLength, 'minReplyLength', 1, 500, true);
  if ('maxReplyLength' in value) update.maxReplyLength = number(value.maxReplyLength, 'maxReplyLength', 1, 500, true);
  if ('selectedProductId' in value) {
    update.selectedProductId = value.selectedProductId === null
      ? null
      : text(value.selectedProductId, 'selectedProductId', 100);
  }
  if (Object.keys(update).length === 0) fail('没有可更新的设置字段');
  return update;
}

export function parseSimulatorComment(body: unknown): CommentInput {
  const value = bodyObject(body);
  if (value.simulated !== true) fail('模拟评论必须显式设置 simulated=true');
  const timestamp = value.timestamp === undefined
    ? Date.now()
    : number(value.timestamp, 'timestamp', 946_684_800_000, 4_102_444_800_000, true);
  return {
    platform: platformParam(value.platform),
    roomId: text(value.roomId, 'roomId', 100),
    userId: text(value.userId, 'userId', 100),
    nickname: text(value.nickname, 'nickname', 100),
    content: text(value.content, 'content', 2000),
    timestamp,
    simulated: true,
  };
}

export function parsePlatformReply(body: unknown): {
  roomId: string;
  userId: string;
  text: string;
  commentId?: string;
} {
  const value = bodyObject(body);
  const result: { roomId: string; userId: string; text: string; commentId?: string } = {
    roomId: text(value.roomId, 'roomId', 100),
    userId: text(value.userId, 'userId', 100),
    text: text(value.text, 'text', 500),
  };
  if (value.commentId !== undefined) result.commentId = text(value.commentId, 'commentId', 100);
  return result;
}

export function parseTtsRequest(body: unknown): string {
  const value = bodyObject(body);
  return text(value.text, 'text', 1000);
}

export function parseLimit(value: unknown): number {
  if (value === undefined) return 100;
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed < 1 || parsed > 200) fail('limit 必须是 1 到 200 之间的整数');
  return parsed;
}
