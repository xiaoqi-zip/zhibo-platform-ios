import { describe, expect, it } from 'vitest';
import WebSocket from 'ws';
import { WebSocketEventPublisher } from '../src/events.js';

describe('WebSocketEventPublisher', () => {
  it('外层 timestamp 使用整数 Unix 毫秒并保留完整 data', () => {
    let message = '';
    const socket = {
      readyState: WebSocket.OPEN,
      send(payload: string) { message = payload; },
    } as unknown as WebSocket;
    const events = new WebSocketEventPublisher();
    events.add(socket);
    events.publish('comment', { id: 'comment-1', timestamp: 1_767_225_600_000 });

    const payload = JSON.parse(message);
    expect(payload.type).toBe('comment');
    expect(payload.data).toEqual({ id: 'comment-1', timestamp: 1_767_225_600_000 });
    expect(Number.isSafeInteger(payload.timestamp)).toBe(true);
  });
});
