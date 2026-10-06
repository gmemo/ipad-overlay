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

// iPad → Mac: Apple Pencil hover position (normalized). active=false when the
// pencil leaves hover range. Receivers that don't understand it skip it.
export interface Hover {
  type: "hover";
  x: number;
  y: number;
  active: boolean;
}

export interface Hello {
  type: "hello";
  role: "ipad" | "mac";
  session?: string;
}

// iPad → Mac remote control: lock/unlock the overlay (edit vs draw mode).
export interface SetEdit {
  type: "set_edit";
  edit: boolean;
}

// iPad → Mac: overlay background mode.
export interface Board {
  type: "board";
  board: "transparent" | "white" | "black";
}

// Mac → iPad: current overlay state, pushed on connect and on change.
export interface State {
  type: "state";
  edit: boolean;
  board: string;
}

// iPad → Mac: call/media quick action.
// "mic" / "cam" / "hand" are app-aware: the Mac forwards the matching keyboard
// shortcut to the detected call app (Zoom, Teams, Meet-in-browser).
// "mic_system" toggles the input device mute at the CoreAudio level.
// "out_mute" toggles the output mute; "vol_up" / "vol_down" step the output
// volume. These three try CoreAudio first and fall back to synthesized media
// keys (Bluetooth absolute-volume devices ignore CoreAudio writes).
export type MediaActionId =
  | "mic" | "cam" | "hand" | "mic_system" | "out_mute" | "vol_up" | "vol_down";

export interface MediaAction {
  type: "media_action";
  action: MediaActionId;
}

// iPad → Mac: absolute output volume. Best effort: devices with absolute
// Bluetooth volume ignore CoreAudio writes — prefer vol_up/vol_down actions.
export interface SetVolume {
  type: "set_volume";
  volume: number; // 0..1
}

// Mac → iPad: media/call state, pushed on connect and on change.
export interface MediaState {
  type: "media_state";
  volume: number;      // 0..1 output volume
  outMuted: boolean;   // output device muted
  micMuted: boolean;   // input device muted (system level)
  app: string | null;  // detected call app label ("Zoom", "Teams", "Meet") or null
  ax: boolean;         // Mac has Accessibility permission (needed for app shortcuts)
  // Whether any app is capturing the camera (CoreMediaIO). Only sent while a
  // call app is detected — in a call, this is effectively "my camera is on".
  cam?: boolean;
  // The detected call app's own mic state, read from its accessibility tree
  // (Teams meeting window button / Zoom menu item). Absent when unknown.
  appMic?: boolean; // true = muted in the app
}

export type Message =
  | Hello
  | StrokeBegin
  | StrokePoint
  | StrokeEnd
  | ClearAll
  | Undo
  | OverlayRect
  | Hover
  | SetEdit
  | Board
  | State
  | MediaAction
  | SetVolume
  | MediaState;
