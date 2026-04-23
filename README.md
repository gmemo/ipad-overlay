# iPad Overlay

Draw on your Mac screen with an iPad + Apple Pencil — for explaining things over any screen share, video call, projector, or recording.

- **iPad** runs a PWA (no Apple dev account needed — just "Add to Home Screen")
- **Mac** runs an Electron app that shows a transparent, always-on-top, click-through overlay rectangle — drag/resize to any part of your ultrawide screen
- iPad strokes stream to the Mac overlay in real time over a local WebSocket

## Project layout

```
ipad-overlay/
├── shared/         shared TS types (stroke protocol)
├── ipad-pwa/       Vite PWA — pencil capture
└── mac-app/        Electron app — transparent overlay + WS server
```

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
