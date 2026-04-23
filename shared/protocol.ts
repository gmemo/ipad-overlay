// Wire protocol between iPad PWA (sender) and Mac overlay (receiver).
// All coordinates are normalized to [0, 1] relative to the iPad's drawing canvas.
// The Mac maps them to the current overlay window's pixel bounds.

export type StrokeId = string;

export type PenTool = "pen" | "highlighter" | "eraser" | "laser";

export interface StrokeBegin {
  type: "stroke_begin";
  id: StrokeId;
  tool: PenTool;
  color: string; // css color
  size: number;  // base width in px at 1.0 overlay scale
}

export interface StrokePoint {
  type: "stroke_point";
  id: StrokeId;
  x: number;        // 0..1
  y: number;        // 0..1
  pressure: number; // 0..1
  t: number;        // ms since stroke begin
}

export interface StrokeEnd {
  type: "stroke_end";
  id: StrokeId;
}

export interface ClearAll {
  type: "clear";
}

export interface Undo {
  type: "undo";
}

// Mac → iPad: tells the PWA the aspect ratio of the current overlay rectangle
// so it can render a matching guide frame on the iPad canvas.
export interface OverlayRect {
  type: "overlay_rect";
  width: number;
  height: number;
}

export interface Hello {
  type: "hello";
  role: "ipad" | "mac";
  session?: string;
}

export type Message =
  | Hello
  | StrokeBegin
  | StrokePoint
  | StrokeEnd
  | ClearAll
  | Undo
  | OverlayRect;
