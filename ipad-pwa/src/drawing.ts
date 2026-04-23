import { getStroke } from "perfect-freehand";
import type { Message, PenTool, StrokeId } from "../../shared/protocol";

function randomId(): string {
  const c: any = typeof crypto !== "undefined" ? crypto : null;
  if (c && typeof c.randomUUID === "function") return c.randomUUID();
  return "id-" + Math.random().toString(36).slice(2, 12) + "-" + Date.now().toString(36);
}

type SendFn = (msg: Message) => void;

interface LocalStroke {
  id: StrokeId;
  tool: PenTool;
  color: string;
  size: number;
  points: Array<[number, number, number]>; // x, y, pressure in canvas px
}

export interface DrawingOptions {
  color: string;
  size: number;
  tool: PenTool;
}

export class Drawing {
  private canvas: HTMLCanvasElement;
  private ctx: CanvasRenderingContext2D;
  private dpr = 1;
  private width = 0;
  private height = 0;

  private strokes: LocalStroke[] = [];
  private current: LocalStroke | null = null;
  private startTime = 0;

  private send: SendFn;
  options: DrawingOptions;

  constructor(canvas: HTMLCanvasElement, send: SendFn, options: DrawingOptions) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d")!;
    this.send = send;
    this.options = options;

    this.resize();
    window.addEventListener("resize", () => this.resize());

    const hasTouch = "ontouchstart" in window || navigator.maxTouchPoints > 0;

    if (hasTouch) {
      canvas.addEventListener("touchstart", this.onTouchStart, { passive: false });
      canvas.addEventListener("touchmove", this.onTouchMove, { passive: false });
      canvas.addEventListener("touchend", this.onTouchEnd);
      canvas.addEventListener("touchcancel", this.onTouchEnd);
    } else {
      // Desktop: pointer events with mouse/trackpad.
      canvas.addEventListener("pointerdown", this.onDown, { passive: false });
      canvas.addEventListener("pointermove", this.onMove, { passive: false });
      canvas.addEventListener("pointerup", this.onUp);
      canvas.addEventListener("pointercancel", this.onUp);
    }
  }

  private activeTouchId: number | null = null;

  undo() {
    this.strokes.pop();
    this.redraw();
    this.send({ type: "undo" });
  }

  clear() {
    this.strokes = [];
    this.current = null;
    this.redraw();
    this.send({ type: "clear" });
  }

  private resize() {
    this.dpr = window.devicePixelRatio || 1;
    this.width = this.canvas.clientWidth;
    this.height = this.canvas.clientHeight;
    this.canvas.width = this.width * this.dpr;
    this.canvas.height = this.height * this.dpr;
    this.ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    this.redraw();
  }

  // Accept all pointer types for now — revisit palm rejection once we confirm
  // capture is working. (Original: pen+mouse only.)
  private isAccepted(_e: PointerEvent): boolean {
    return true;
  }

  private onDown = (e: PointerEvent) => {
    if (!this.isAccepted(e)) return;
    e.preventDefault();
    this.canvas.setPointerCapture(e.pointerId);

    const id = randomId();
    this.startTime = performance.now();
    this.current = {
      id,
      tool: this.options.tool,
      color: this.options.color,
      size: this.options.size,
      points: []
    };

    this.send({
      type: "stroke_begin",
      id,
      tool: this.options.tool,
      color: this.options.color,
      size: this.options.size
    });

    this.pushPoint(e);
  };

  private onMove = (e: PointerEvent) => {
    if (!this.current || !this.isAccepted(e)) return;
    e.preventDefault();
    const events = e.getCoalescedEvents?.() ?? [e];
    for (const ev of events) this.pushPoint(ev);
    this.redraw();
  };

  private onUp = (e: PointerEvent) => {
    if (!this.current) return;
    const id = this.current.id;
    if (this.current.tool !== "laser") {
      this.strokes.push(this.current);
    }
    this.current = null;
    this.send({ type: "stroke_end", id });
    this.redraw();
    try {
      this.canvas.releasePointerCapture(e.pointerId);
    } catch {}
  };

  // --- Touch fallback (iOS Safari) ---

  private onTouchStart = (e: TouchEvent) => {
    try {
      if (this.current) return;
      // Palm rejection: only accept Apple Pencil. iOS marks Pencil as "stylus".
      const stylus = Array.from(e.changedTouches).find(
        (t) => (t as any).touchType === "stylus"
      );
      if (!stylus) return;
      e.preventDefault();
      const t = stylus;
      this.activeTouchId = t.identifier;

      const id = randomId();
      this.startTime = performance.now();
      this.current = {
        id,
        tool: this.options.tool,
        color: this.options.color,
        size: this.options.size,
        points: []
      };
      this.send({
        type: "stroke_begin",
        id,
        tool: this.options.tool,
        color: this.options.color,
        size: this.options.size
      });
      this.pushTouchPoint(t);
    } catch (err: any) {
      console.error("onTouchStart failed", err);
    }
  };

  private onTouchMove = (e: TouchEvent) => {
    if (!this.current) return;
    e.preventDefault();
    for (const t of Array.from(e.changedTouches)) {
      if (t.identifier !== this.activeTouchId) continue;
      this.pushTouchPoint(t);
    }
    this.redraw();
  };

  private onTouchEnd = (e: TouchEvent) => {
    if (!this.current) return;
    for (const t of Array.from(e.changedTouches)) {
      if (t.identifier !== this.activeTouchId) continue;
      const id = this.current.id;
      if (this.current.tool !== "laser") {
        this.strokes.push(this.current);
      }
      this.current = null;
      this.activeTouchId = null;
      this.send({ type: "stroke_end", id });
      this.redraw();
      return;
    }
  };

  private pushTouchPoint(t: Touch) {
    if (!this.current) return;
    const rect = this.canvas.getBoundingClientRect();
    const x = t.clientX - rect.left;
    const y = t.clientY - rect.top;
    const rawForce = (t as any).force as number | undefined;
    const pressure = typeof rawForce === "number" && rawForce > 0 ? rawForce : 0.5;
    this.current.points.push([x, y, pressure]);
    this.send({
      type: "stroke_point",
      id: this.current.id,
      x: x / this.width,
      y: y / this.height,
      pressure,
      t: performance.now() - this.startTime
    });
  }

  private pushPoint(e: PointerEvent) {
    if (!this.current) return;
    const rect = this.canvas.getBoundingClientRect();
    const x = e.clientX - rect.left;
    const y = e.clientY - rect.top;
    const pressure = e.pressure === 0 && e.pointerType === "mouse" ? 0.5 : e.pressure;
    this.current.points.push([x, y, pressure]);

    this.send({
      type: "stroke_point",
      id: this.current.id,
      x: x / this.width,
      y: y / this.height,
      pressure,
      t: performance.now() - this.startTime
    });
  }

  private redraw() {
    this.ctx.clearRect(0, 0, this.width, this.height);
    for (const s of this.strokes) this.drawStroke(s);
    if (this.current) this.drawStroke(this.current);

    // Eraser cursor: outline at the current pencil tip while erasing.
    if (this.current?.tool === "eraser" && this.current.points.length > 0) {
      const [x, y] = this.current.points[this.current.points.length - 1];
      const r = Math.max(12, this.options.size * 6); // matches destination-out stroke width
      this.ctx.save();
      this.ctx.strokeStyle = "rgba(255, 255, 255, 0.85)";
      this.ctx.lineWidth = 1.5;
      this.ctx.beginPath();
      this.ctx.arc(x, y, r, 0, Math.PI * 2);
      this.ctx.stroke();
      this.ctx.restore();
    }
  }

  private drawStroke(s: LocalStroke) {
    if (s.points.length === 0) return;
    const isEraser = s.tool === "eraser";
    const isHighlighter = s.tool === "highlighter";
    const path = getStroke(s.points, {
      size: s.size * (isHighlighter ? 3 : isEraser ? 6 : 1),
      thinning: isHighlighter || isEraser ? 0 : 0.5,
      smoothing: 0.5,
      streamline: 0.5,
      simulatePressure: false
    });
    this.ctx.save();
    if (isEraser) {
      this.ctx.globalCompositeOperation = "destination-out";
      this.ctx.fillStyle = "#000"; // color irrelevant under destination-out
    } else {
      this.ctx.fillStyle = s.color;
      this.ctx.globalAlpha = isHighlighter ? 0.35 : 1;
    }
    this.ctx.beginPath();
    for (let i = 0; i < path.length; i++) {
      const [x, y] = path[i];
      if (i === 0) this.ctx.moveTo(x, y);
      else this.ctx.lineTo(x, y);
    }
    this.ctx.closePath();
    this.ctx.fill();
    this.ctx.restore();
  }
}
