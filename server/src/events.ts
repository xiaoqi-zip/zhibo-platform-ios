import WebSocket from 'ws';

export interface EventPublisher {
  publish(type: string, data: unknown): void;
}

export class WebSocketEventPublisher implements EventPublisher {
  private readonly sockets = new Set<WebSocket>();

  add(socket: WebSocket): void {
    this.sockets.add(socket);
  }

  remove(socket: WebSocket): void {
    this.sockets.delete(socket);
  }

  publish(type: string, data: unknown): void {
    const message = JSON.stringify({ type, data, timestamp: Date.now() });
    for (const socket of this.sockets) {
      if (socket.readyState === WebSocket.OPEN) socket.send(message);
    }
  }
}
