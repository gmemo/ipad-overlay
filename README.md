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
