export const PLATFORMS = ['custom', 'douyin', 'kuaishou', 'wechat', 'bilibili'] as const;

export type Platform = (typeof PLATFORMS)[number];

export interface Product {
  id: string;
  name: string;
  category: string;
  description: string;
  sellingPoints: string[];
  price: number;
  serviceArea: string;
  disclaimers: string[];
  enabled: boolean;
  createdAt: number;
  updatedAt: number;
}

export type ProductInput = Omit<Product, 'id' | 'createdAt' | 'updatedAt'>;
export type ProductUpdate = Partial<ProductInput>;

export interface Comment {
  id: string;
  platform: Platform;
  roomId: string;
  userId: string;
  nickname: string;
  content: string;
  timestamp: number;
  simulated: boolean;
  blocked: boolean;
  blockedReason: string | null;
}

export type CommentInput = Omit<Comment, 'id' | 'blocked' | 'blockedReason'>;

export type ReplyStatus = 'queued' | 'sent' | 'blocked' | 'failed' | 'skipped';
export type ReplySource = 'automatic' | 'retry' | 'manual';
export type TtsStatus = 'not_requested' | 'success' | 'failed';

export interface ReplyLog {
  id: string;
  commentId: string | null;
  platform: Platform;
  roomId: string;
  userId: string;
  source: ReplySource;
  text: string;
  status: ReplyStatus;
  reason: string | null;
  ttsStatus: TtsStatus;
  audioUrl: string | null;
  simulated: boolean;
  createdAt: number;
}

export type ReplyLogInput = Omit<ReplyLog, 'id' | 'createdAt'>;
export type ReplyLogUpdate = Partial<Pick<ReplyLog, 'status' | 'reason' | 'ttsStatus' | 'audioUrl'>>;

export interface AutomationSettings {
  enabled: boolean;
  autoTextReply: boolean;
  autoTTS: boolean;
  semanticEnabled: boolean;
  blockedWords: string[];
  sensitiveWords: string[];
  roomCooldownSeconds: number;
  userCooldownSeconds: number;
  hourlyReplyLimit: number;
  minReplyLength: number;
  maxReplyLength: number;
  selectedProductId: string | null;
}

export type SettingsUpdate = Partial<AutomationSettings>;

export interface ProcessingResult {
  comment: Comment;
  reply: ReplyLog;
}
