// Electron main process: transparent overlay window + self-hosting HTTP/WS server.
const { app, BrowserWindow, globalShortcut, ipcMain, Menu, Tray, nativeImage, screen } = require("electron");
const path = require("path");
const fs = require("fs");
const QRCode = require("qrcode");
const { start: startHttpWs } = require("./server");

const PORT = 8787;
const DEV_URL = "http://localhost:5174";
const isDev = !app.isPackaged;

// Where the iPad PWA's built files live. In dev, they aren't bundled — the
// iPad is expected to open Vite directly. In prod, they're copied into the
// app package so Electron can serve them on the same origin as the WebSocket.
function resolvePwaDir() {
  if (isDev) return null;
  const candidates = [
    path.join(__dirname, "pwa-dist"),
    path.join(process.resourcesPath || "", "pwa-dist")
  ];
  for (const c of candidates) {
    try {
      if (fs.statSync(c).isDirectory()) return c;
    } catch {}
  }
  console.warn("[server] pwa-dist not found; PWA will not be served.");
  return null;
}

let win = null;
let tray = null;
let editMode = true; // start in Edit mode so the window is visible on first launch

function createWindow() {
  const display = screen.getPrimaryDisplay();
  // Start centered, ~60% of screen width, 16:9 — user will drag/resize.
  const w = Math.min(1280, Math.round(display.workArea.width * 0.6));
  const h = Math.round(w * 9 / 16);

  win = new BrowserWindow({
    x: display.workArea.x + Math.round((display.workArea.width - w) / 2),
    y: display.workArea.y + Math.round((display.workArea.height - h) / 2),
    width: w,
    height: h,
    frame: false,
    transparent: true,
    backgroundColor: "#00000000",
    hasShadow: false,
    resizable: true,
    alwaysOnTop: true,
    skipTaskbar: false,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false
    }
  });

  win.setAlwaysOnTop(true, "screen-saver");
  win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });

  if (isDev) {
    win.loadURL(DEV_URL);
  } else {
    win.loadFile(path.join(__dirname, "dist-renderer/index.html"));
  }

  // Notify iPad whenever the overlay rectangle changes so the guide updates.
  const emitBounds = () => {
    const b = win.getBounds();
    server.sendToClients({ type: "overlay_rect", width: b.width, height: b.height });
  };
  win.on("resize", emitBounds);
  win.on("move", emitBounds);

  win.on("closed", () => {
    win = null;
  });

  // Kick off with current bounds after the renderer attaches listeners.
  setTimeout(emitBounds, 500);
}

function applyMode() {
  if (!win) return;
  if (editMode) {
    win.setIgnoreMouseEvents(false);
    win.webContents.send("mode", "edit");
  } else {
    win.setIgnoreMouseEvents(true, { forward: true });
    win.webContents.send("mode", "draw");
  }
  refreshTray();
}

function toggleMode() {
  editMode = !editMode;
  applyMode();
}

let server = null;

function buildTrayMenu() {
  return Menu.buildFromTemplate([
    {
      label: editMode ? "🔒 Lock (Draw Mode)" : "✏️  Unlock (Edit Mode)",
      accelerator: "CommandOrControl+Shift+E",
      click: () => toggleMode()
    },
    { type: "separator" },
    {
      label: "Clear All",
      accelerator: "CommandOrControl+Shift+K",
      click: () => win?.webContents.send("ws-message", { type: "clear" })
    },
    {
      label: "Undo Last Stroke",
      accelerator: "CommandOrControl+Shift+Z",
      click: () => win?.webContents.send("ws-message", { type: "undo" })
    },
    { type: "separator" },
    {
      label: "Show Pair Info…",
      click: () => win?.webContents.send("show-pair")
    },
    { type: "separator" },
    { label: "Quit", role: "quit" }
  ]);
}

function refreshTray() {
  if (!tray) return;
  tray.setTitle(editMode ? "✏️" : "🔒");
  tray.setContextMenu(buildTrayMenu());
}

function createTray() {
  // Empty icon + emoji title — works without bundling image assets.
  tray = new Tray(nativeImage.createEmpty());
  tray.setToolTip("iPad Overlay");
  refreshTray();
}

function buildAppMenu() {
  const template = [
    {
      label: app.name,
      submenu: [{ role: "about" }, { type: "separator" }, { role: "quit" }]
    },
    {
      label: "Overlay",
      submenu: [
        {
          label: "Toggle Edit / Draw Mode",
          accelerator: "CommandOrControl+Shift+E",
          click: () => toggleMode()
        },
        { type: "separator" },
        {
          label: "Clear All",
          accelerator: "CommandOrControl+Shift+K",
          click: () => win?.webContents.send("ws-message", { type: "clear" })
        },
        {
          label: "Undo Last Stroke",
          accelerator: "CommandOrControl+Shift+Z",
          click: () => win?.webContents.send("ws-message", { type: "undo" })
        },
        { type: "separator" },
        {
          label: "Show Pair Info…",
          click: () => win?.webContents.send("show-pair")
        }
      ]
    },
    { role: "editMenu" },
    { role: "viewMenu" },
    { role: "windowMenu" }
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

app.whenReady().then(async () => {
  const pwaDir = resolvePwaDir();
  server = startHttpWs({
    port: PORT,
    pwaDir,
    onMessage: (msg) => {
      if (win) win.webContents.send("ws-message", msg);
    }
  });

  // server.url is http://<lan-ip>:<port>. In prod that's also the PWA URL
  // (iPad opens it in Safari); in dev iPad still uses the Vite URL manually.
  const pairUrl = server.url;
  const qrDataUrl = await QRCode.toDataURL(pairUrl, { margin: 1, scale: 6 });

  ipcMain.handle("get-pair-info", () => ({ url: pairUrl, qr: qrDataUrl }));
  ipcMain.handle("get-mode", () => (editMode ? "edit" : "draw"));
  ipcMain.on("toggle-mode", () => toggleMode());

  buildAppMenu();
  createTray();
  createWindow();
  applyMode();

  const regE = globalShortcut.register("CommandOrControl+Shift+E", toggleMode);
  const regK = globalShortcut.register("CommandOrControl+Shift+K", () => {
    if (win) win.webContents.send("ws-message", { type: "clear" });
  });
  const regZ = globalShortcut.register("CommandOrControl+Shift+Z", () => {
    if (win) win.webContents.send("ws-message", { type: "undo" });
  });
  console.log("[shortcuts] E:", regE, "K:", regK, "Z:", regZ);
  if (!regE) {
    console.warn(
      "[shortcuts] ⌘⇧E failed to register — another app has claimed it. Use the tray icon (top-right menu bar) to toggle."
    );
  }
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") app.quit();
});

app.on("will-quit", () => {
  globalShortcut.unregisterAll();
});
