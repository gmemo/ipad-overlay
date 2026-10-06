# iPad Overlay

Draw on your Mac screen with an iPad + Apple Pencil — for explaining things over any screen share, video call, projector, or recording.

- **iPad** runs a PWA (no Apple dev account needed — just "Add to Home Screen")
- **Mac** runs an Electron app that shows a transparent, always-on-top, click-through overlay rectangle — drag/resize to any part of your ultrawide screen
- iPad strokes stream to the Mac overlay in real time over a local WebSocket

## Project layout

```
ipad-overlay/
├── shared/         shared TS types (stroke protocol)
├── ipad-pwa/       Vite PWA — pencil capture (web fallback)
├── ipad-app/       Native iPadOS app (SwiftUI) — full-fidelity Pencil capture
├── mac-app/        Electron app — transparent overlay + WS server (legacy)
└── mac-native/     Native macOS app (Swift/AppKit) — overlay + WS server
```

## Native Mac app (`mac-native/`)

Menu-bar app (no Dock icon) that replaces the Electron overlay using the same AppKit APIs Electron wraps — see `docs/swift-vs-electron-overlay.md` for the evidence-based comparison. Same features, single process:

- Transparent, always-on-top (`.screenSaver` level), click-through overlay window; visible on all Spaces and over fullscreen apps; captured by screen sharing (default `sharingType`)
- Edit mode (dashed border, drag anywhere, resize from edges) vs Draw mode (click-through), toggled with **⌘⇧E**; **⌘⇧K** clear, **⌘⇧Z** undo — global hotkeys via Carbon, no permissions needed
- Built-in WebSocket server on port `8787` (Network.framework) — the iPad app connects directly; QR pairing panel with the `ws://` URL
- **Peer-to-peer transport (AWDL):** a second listener advertises `_ipadoverlay._tcp` over Bonjour with `includePeerToPeer` — the iPad discovers the Mac by name and connects over direct device-to-device WiFi when no shared network exists (length-prefixed JSON frames instead of WebSocket). The status pill on the iPad shows `P2P` when the AWDL path is in use. QR/WS remains as fallback.
- Renders strokes with the same variable-width ink outline as the iPad app

Build: `cd mac-native && xcodegen generate && open OverlayMac.xcodeproj` (or `xcodebuild -scheme OverlayMac build`). Note: the Electron app and the native app both use port 8787 — run one at a time.

## Native iPad app (`ipad-app/`)

A native SwiftUI app that speaks the same WebSocket protocol as the PWA, so it works against either Mac app unchanged — built on **PencilKit**:

- **`PKCanvasView`** renders local ink with Apple's Metal engine (wet ink, predicted touches, ProMotion) — the same drawing feel as Notes
- **`PKToolPicker`** is the system tool palette (pen, marker, eraser, full color picker, width options) plus a **custom Laser item** (iOS 18 API)
- Pencil **double-tap / squeeze / hover** are handled natively by PencilKit
- A non-recognizing "spy" gesture recognizer taps the raw touch stream — **240 Hz coalesced points with real pressure** — and mirrors every stroke over the wire while PencilKit draws
- Native **undo/redo** (three-finger gestures, top-bar buttons) is mirrored to the Mac via a stroke journal (redo replays the recorded stroke)
- Palm rejection via `drawingPolicy` (toggleable), screen never sleeps, QR pairing (camera) or manual `ws://<mac-ip>:8787`
- The canvas is sized to the Mac overlay's aspect ratio, so the mapping is 1:1 with no distortion

Known divergence (until protocol v2): the iPad's bitmap eraser edits strokes locally, while the Mac renders eraser passes as destination-out paint — close, not identical.

### Call controls (Stream Deck-style panel)

A floating glass panel (the remote icon in the control bar) turns the iPad into a quick-actions deck for the call running on the Mac:

- **Mic / Camera / Raise hand** — app-aware: the Mac detects Zoom, Microsoft Teams, or Google Meet (browser tab) and forwards each app's own keyboard shortcut. With no call app running, the Mic tile falls back to the system-level mute.
- **Kill mic system-wide** — mutes the input device via CoreAudio, regardless of app. Note: call apps still show you as "unmuted" to others; it's a hardware-style kill switch.
- **Output volume / mute** — steps the Mac's volume in system ticks and toggles mute, with the real level mirrored back live. Uses CoreAudio when the output device honors it and synthesized media keys when it doesn't (Bluetooth absolute-volume devices like AirPods).

App shortcuts and media keys require granting **Accessibility** to the Mac app once (System Settings → Privacy & Security → Accessibility); the panel shows a hint until it's granted. State (`media_state`) is pushed by the Mac on connect and on every change, so the panel reflects reality even when volume is changed on the Mac itself.

Build: `cd ipad-app && xcodegen generate && open IpadOverlay.xcodeproj` (project is generated from `project.yml`; requires Xcode + [xcodegen](https://github.com/yonaskolb/XcodeGen)). Run on a real iPad via your Apple ID (free provisioning works; no paid account needed for personal use).

## First-time setup

```bash
cd ~/Projects/playground/ipad-overlay
npm install
```

## Running (dev)

Two terminals:

```bash
# Terminal 1 — iPad PWA (Vite dev server, LAN-exposed)
npm run dev:pwa

# Terminal 2 — Mac overlay app (Electron)
npm run dev:mac
```

On iPad: open the URL Vite prints (e.g. `http://192.168.x.x:5173`) in Safari, tap Share → Add to Home Screen. Launch from home screen for fullscreen PWA.

On first launch, the Mac app shows a QR code with its local WebSocket URL. Scan from iPad (in the PWA) to pair.

## Modes (Mac app)

- `⌘⇧E` — toggle **Edit mode** (visible border, draggable, resizable) vs **Draw mode** (click-through, invisible window chrome, only your strokes show)
- `⌘⇧K` — clear canvas
- `⌘⇧Z` — undo last stroke

## How the overlay rectangle works (ultrawide-friendly)

The Electron window IS the overlay rectangle. You drag/resize it in Edit mode to cover whichever part of your screen you want to annotate — a single window on your ultrawide, a code editor pane, a meeting window, whatever. The iPad canvas maps 1:1 (normalized coords) to that rectangle. The iPad shows a live aspect-ratio guide matching the rectangle so your hand movements feel proportional.

Because the overlay is part of the actual screen pixels, anything that captures your screen captures your strokes too — screen share (Zoom, Meet, Teams, Slack huddles, Discord), remote desktop, projector output, screen recording, OBS / live streams.

## How it's built

Small monorepo, three workspaces, one shared wire protocol:

- **`shared/protocol.ts`** — TypeScript types for every message on the wire. Stroke coords are normalized `0..1` so the iPad canvas maps cleanly to whatever size the Mac overlay currently is.
- **`ipad-pwa/`** — Vite + TypeScript PWA. Captures Apple Pencil via pointer events (pressure, tilt), renders local strokes with [`perfect-freehand`](https://github.com/steveruizok/perfect-freehand), and ships each `stroke_begin` / `stroke_point` / `stroke_end` over a WebSocket. `vite-plugin-pwa` gives it a service worker + manifest so "Add to Home Screen" works offline once installed.
- **`mac-app/`** — Electron. The main process (`main.js`) owns a transparent, frameless, `alwaysOnTop` `BrowserWindow` — that window *is* the overlay rectangle. Draw mode calls `win.setIgnoreMouseEvents(true, { forward: true })` so clicks go through to whatever is underneath; Edit mode turns it back off so you can drag/resize. The renderer draws incoming strokes on a `<canvas>`.
- **Packaging** — `electron-builder` produces a universal macOS `.dmg` (arm64 + x64). Build order: Vite builds the PWA → files get copied into `mac-app/pwa-dist/` → Vite builds the Electron renderer → electron-builder bundles everything into the app.

## The app runs its own server for both devices

The Mac app self-hosts a single Node HTTP + WebSocket server on port `8787` (`mac-app/server.js`) — same port, same origin, both protocols:

1. **On launch**, Electron detects the Mac's LAN IP (`os.networkInterfaces()`) and starts the server bound to `0.0.0.0`.
2. It generates a QR code for `http://<lan-ip>:8787` using the `qrcode` npm package.
3. **iPad opens that URL in Safari** → the server serves the built PWA (HTML/JS/CSS) straight from `pwa-dist/`. Add it to the home screen once; from then on the PWA launches fullscreen.
4. **The PWA opens a WebSocket back to the same origin** — no mixed-content issues, no pairing codes, no cloud relay. Strokes stream Mac ↔ iPad directly.

**Caveat: both devices must be on the same local network.** No internet is involved at runtime — no signalling server, no NAT traversal, no account. Pleasant side effects: your strokes never leave your LAN, and the app keeps working with the WiFi router offline. Less pleasant: corporate or public WiFi with *client isolation* will block iPad ↔ Mac traffic even though both show as "connected"; you'll need a network where peer-to-peer LAN is allowed (home WiFi, personal hotspot, etc.).

## Could this run on other devices?

Shipped as "iPad + Mac" but the design isn't really Apple-specific. Informational only — **no work has been done to support any of this**, I'm just noting what would and wouldn't transfer if someone wanted to take it further.

### Tablet side (the PWA) — mostly free

It's a plain web PWA built on `PointerEvent` — nothing iOS-specific. Any modern stylus-capable browser should work as-is:

- **Android tablets with S-Pen** (Galaxy Tab / Note), **Chromebooks** with stylus, **Surface** with Surface Pen — all expose `pointerType === "pen"` and `pressure` through the same API that `perfect-freehand` consumes. Android Chrome also supports "Add to Home Screen" for the PWA install flow.
- **Plain touch devices without a pen** work but lose pressure — strokes come in at constant pressure and look chunkier/uniform.
- **Laptops / desktops with a trackpad or mouse** can technically "draw" — more of a novelty than a use case.

### Overlay side (the Electron app) — works cross-platform with small fixes

Electron itself runs on macOS, Windows, and Linux. `CommandOrControl+Shift+X` already adapts per-OS, and `alwaysOnTop` / `transparent` / `setIgnoreMouseEvents` all exist everywhere. The real gotchas in the current code:

1. `tray.setTitle("✏️")` is **macOS-only** — on Windows/Linux the tray needs an actual icon image, not an emoji label. This would silently fail.
2. `electron-builder.json` only defines a `mac dmg` target — a cross-platform build adds `nsis` (Windows) and `AppImage` / `deb` (Linux) targets.
3. Transparent click-through windows are solid on Windows, spottier on Linux — they depend on the compositor (works on KDE/GNOME with compositing on; breaks on bare X11).
4. `visibleOnAllWorkspaces` and the `"screen-saver"` always-on-top level are macOS Spaces concepts — they degrade to no-ops elsewhere, not a blocker.
