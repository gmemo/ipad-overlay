import type { Message, OverlayRect } from "../../shared/protocol";

type Listener = (msg: Message) => void;

export class Connection {
  private ws: WebSocket | null = null;
  private url: string | null = null;
  private listeners = new Set<Listener>();
  private statusListeners = new Set<(s: Status) => void>();
  private reconnectTimer: number | null = null;
  private shouldReconnect = false;

  get status(): Status {
    if (!this.ws) return "disconnected";
    if (this.ws.readyState === WebSocket.OPEN) return "connected";
    if (this.ws.readyState === WebSocket.CONNECTING) return "connecting";
    return "disconnected";
  }

  connect(url: string) {
    this.url = url;
    this.shouldReconnect = true;
    this.open();
  }

  disconnect() {
    this.shouldReconnect = false;
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    this.ws?.close();
    this.ws = null;
    this.emitStatus();
  }

  send(msg: Message) {
    if (this.ws?.readyState === WebSocket.OPEN) {
      this.ws.send(JSON.stringify(msg));
    }
  }

  onMessage(fn: Listener) {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  onStatus(fn: (s: Status) => void) {
    this.statusListeners.add(fn);
    fn(this.status);
    return () => this.statusListeners.delete(fn);
  }

  private open() {
    if (!this.url) return;
    try {
      this.ws = new WebSocket(this.url);
    } catch (err) {
      console.error("ws open failed", err);
      this.scheduleReconnect();
      return;
    }

    this.emitStatus();

    this.ws.addEventListener("open", () => {
      this.emitStatus();
      this.send({ type: "hello", role: "ipad" });
    });

    this.ws.addEventListener("message", (e) => {
      try {
        const msg = JSON.parse(e.data) as Message;
        this.listeners.forEach((fn) => fn(msg));
      } catch {
        // ignore
      }
    });

    this.ws.addEventListener("close", () => {
      this.emitStatus();
      if (this.shouldReconnect) this.scheduleReconnect();
    });

    this.ws.addEventListener("error", () => {
      this.ws?.close();
    });
  }

  private scheduleReconnect() {
    if (this.reconnectTimer) return;
    this.reconnectTimer = window.setTimeout(() => {
      this.reconnectTimer = null;
      this.open();
    }, 1500);
  }

  private emitStatus() {
    const s = this.status;
    this.statusListeners.forEach((fn) => fn(s));
  }
}

export type Status = "connected" | "connecting" | "disconnected";
export type { OverlayRect };
