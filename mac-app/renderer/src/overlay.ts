import { getStroke } from "perfect-freehand";
import type { Message, PenTool, StrokeId } from "../../../shared/protocol";

interface IncomingStroke {
  id: StrokeId;
  tool: PenTool;
  color: string;
  size: number;
  points: Array<[number, number, number]>;
  done: boolean;
}

interface LaserPoint {
  x: number;
  y: number;
  t: number;
  color: string;
  size: number;
}

const LASER_LIFETIME_MS = 500;

export class OverlayCanvas {
  private canvas: HTMLCanvasElement;
  private ctx: CanvasRenderingContext2D;
  private strokes = new Map<StrokeId, IncomingStroke>();
  private order: StrokeId[] = [];
  private laserPoints: LaserPoint[] = [];
  private dpr = 1;
  private width = 0;
  private height = 0;
  private dirty = false;

  constructor(canvas: HTMLCanvasElement) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d")!;
    this.resize();
    window.addEventListener("resize", () => this.resize());
    requestAnimationFrame(this.loop);
  }

  handle(msg: Message) {
    switch (msg.type) {
      case "stroke_begin": {
        const s: IncomingStroke = {
          id: msg.id,
          tool: msg.tool,
          color: msg.color,
          size: msg.size,
          points: [],
          done: false
        };
        this.strokes.set(msg.id, s);
        // Laser strokes are never added to the undo/render order.
        if (msg.tool !== "laser") this.order.push(msg.id);
        this.dirty = true;
        break;
      }
      case "stroke_point": {
        const s = this.strokes.get(msg.id);
        if (!s) return;
        if (s.tool === "laser") {
          this.laserPoints.push({
            x: msg.x,
            y: msg.y,
            t: performance.now(),
            color: s.color,
            size: s.size
          });
        } else {
          s.points.push([msg.x, msg.y, msg.pressure]);
        }
        this.dirty = true;
        break;
      }
      case "stroke_end": {
        const s = this.strokes.get(msg.id);
        if (!s) break;
        if (s.tool === "laser") {
          // Drop stroke record; trail fades out on its own.
          this.strokes.delete(msg.id);
        } else {
          s.done = true;
        }
        this.dirty = true;
        break;
      }
      case "undo": {
        const id = this.order.pop();
        if (id) {
          this.strokes.delete(id);
          this.dirty = true;
        }
        break;
      }
      case "clear": {
        this.strokes.clear();
        this.order = [];
        this.laserPoints = [];
        this.dirty = true;
        break;
      }
    }
  }

  private loop = () => {
    // Expire old laser points and keep the loop dirty while any remain.
    const now = performance.now();
    if (this.laserPoints.length > 0) {
      const before = this.laserPoints.length;
      this.laserPoints = this.laserPoints.filter((p) => now - p.t < LASER_LIFETIME_MS);
      if (this.laserPoints.length !== before || this.laserPoints.length > 0) {
        this.dirty = true;
      }
    }

    if (this.dirty) {
      this.redraw();
      this.dirty = false;
    }
    requestAnimationFrame(this.loop);
  };

  private resize() {
    this.dpr = window.devicePixelRatio || 1;
    this.width = this.canvas.clientWidth;
    this.height = this.canvas.clientHeight;
    this.canvas.width = Math.max(1, Math.floor(this.width * this.dpr));
    this.canvas.height = Math.max(1, Math.floor(this.height * this.dpr));
    this.ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    this.dirty = true;
  }

  private redraw() {
    this.ctx.clearRect(0, 0, this.width, this.height);

    // Persistent strokes
    for (const id of this.order) {
      const s = this.strokes.get(id);
      if (!s || s.points.length === 0) continue;
      const isEraser = s.tool === "eraser";
      const isHighlighter = s.tool === "highlighter";
      const scaled: Array<[number, number, number]> = s.points.map(([x, y, p]) => [
        x * this.width,
        y * this.height,
        p
      ]);
      const path = getStroke(scaled, {
        size: s.size * (isHighlighter ? 3 : isEraser ? 6 : 1),
        thinning: isHighlighter || isEraser ? 0 : 0.5,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: false,
        last: s.done
      });
      this.ctx.save();
      if (isEraser) {
        this.ctx.globalCompositeOperation = "destination-out";
        this.ctx.fillStyle = "#000";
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

    // Laser trail — bright glowing dots fading over LASER_LIFETIME_MS
    if (this.laserPoints.length > 0) {
      const now = performance.now();
      for (const p of this.laserPoints) {
        const age = now - p.t;
        const opacity = Math.max(0, 1 - age / LASER_LIFETIME_MS);
        const x = p.x * this.width;
        const y = p.y * this.height;
        const core = Math.max(4, p.size * 1.5);
        const glow = core * 3;

        // outer glow
        this.ctx.fillStyle = p.color;
        this.ctx.globalAlpha = opacity * 0.25;
        this.ctx.beginPath();
        this.ctx.arc(x, y, glow, 0, Math.PI * 2);
        this.ctx.fill();

        // core
        this.ctx.globalAlpha = opacity;
        this.ctx.beginPath();
        this.ctx.arc(x, y, core, 0, Math.PI * 2);
        this.ctx.fill();
      }
      this.ctx.globalAlpha = 1;
    }
  }
}
