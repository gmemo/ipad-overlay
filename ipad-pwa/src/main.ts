import { Connection } from "./connection";
import { Drawing } from "./drawing";
import type { PenTool } from "../../shared/protocol";

const canvas = document.getElementById("canvas") as HTMLCanvasElement;
const statusEl = document.getElementById("status") as HTMLDivElement;
const guideEl = document.getElementById("guide") as HTMLDivElement;
const pairBtn = document.getElementById("pair-btn") as HTMLButtonElement;
const pairDialog = document.getElementById("pair") as HTMLDialogElement;
const pairInput = document.getElementById("pair-url") as HTMLInputElement;

const conn = new Connection();
const drawing = new Drawing(canvas, (msg) => conn.send(msg), {
  color: "#0a84ff",
  size: 4,
  tool: "pen"
});

// --- Status indicator
conn.onStatus((s) => {
  statusEl.textContent = s;
  statusEl.classList.toggle("connected", s === "connected");
});

// --- Overlay rect guide
conn.onMessage((msg) => {
  if (msg.type !== "overlay_rect") return;
  const { width, height } = msg;
  const ratio = width / height;
  const viewport = canvas.getBoundingClientRect();
  const vRatio = viewport.width / viewport.height;
  let w: number;
  let h: number;
  if (ratio > vRatio) {
    w = viewport.width * 0.9;
    h = w / ratio;
  } else {
    h = viewport.height * 0.9;
    w = h * ratio;
  }
  guideEl.style.width = `${w}px`;
  guideEl.style.height = `${h}px`;
  guideEl.style.left = `${(viewport.width - w) / 2}px`;
  guideEl.style.top = `${(viewport.height - h) / 2}px`;
  guideEl.classList.add("active");
});

// --- Toolbar
document.querySelectorAll<HTMLButtonElement>(".tool").forEach((btn) => {
  btn.addEventListener("click", () => {
    document.querySelectorAll(".tool").forEach((b) => b.classList.remove("active"));
    btn.classList.add("active");
    drawing.options.tool = btn.dataset.tool as PenTool;
  });
});

document.querySelectorAll<HTMLButtonElement>(".swatch").forEach((btn) => {
  btn.addEventListener("click", () => {
    document.querySelectorAll(".swatch").forEach((b) => b.classList.remove("active"));
    btn.classList.add("active");
    drawing.options.color = btn.dataset.color!;
  });
});

const sizeInput = document.getElementById("size") as HTMLInputElement;
sizeInput.addEventListener("input", () => {
  drawing.options.size = Number(sizeInput.value);
});

document.getElementById("undo")!.addEventListener("click", () => drawing.undo());
document.getElementById("clear")!.addEventListener("click", () => drawing.clear());

// --- Toolbar collapse / expand ---
const toolbar = document.getElementById("toolbar") as HTMLDivElement;
const COLLAPSED_KEY = "overlay:toolbar-collapsed";

function setCollapsed(v: boolean) {
  toolbar.dataset.collapsed = String(v);
  localStorage.setItem(COLLAPSED_KEY, String(v));
}
function toggleCollapsed() {
  setCollapsed(toolbar.dataset.collapsed !== "true");
}
setCollapsed(localStorage.getItem(COLLAPSED_KEY) === "true");

document.getElementById("collapse")!.addEventListener("click", () => setCollapsed(true));
document.getElementById("expand")!.addEventListener("click", () => setCollapsed(false));

// --- Pairing
const STORAGE_KEY = "overlay:ws-url";

// Same-origin auto-connect. If this PWA was served from the Mac app's
// built-in server (http://<mac-ip>:8787/), derive the WS URL from the page URL —
// no pairing needed.
function sameOriginWsUrl(): string | null {
  const { protocol, host } = window.location;
  if (!protocol.startsWith("http")) return null;
  // Vite dev servers run on 517x; in that case require manual pairing.
  if (/:517\d/.test(host)) return null;
  const wsProto = protocol === "https:" ? "wss:" : "ws:";
  return `${wsProto}//${host}`;
}

const autoUrl = sameOriginWsUrl();
const saved = localStorage.getItem(STORAGE_KEY);
if (autoUrl) conn.connect(autoUrl);
else if (saved) conn.connect(saved);

pairBtn.addEventListener("click", () => {
  pairInput.value = localStorage.getItem(STORAGE_KEY) ?? "";
  pairDialog.showModal();
});

pairDialog.addEventListener("close", () => {
  if (pairDialog.returnValue === "ok" && pairInput.value) {
    localStorage.setItem(STORAGE_KEY, pairInput.value);
    conn.disconnect();
    conn.connect(pairInput.value);
  }
});

// Allow pairing via ?ws=... query param (e.g. QR code deep link)
const params = new URLSearchParams(location.search);
const wsParam = params.get("ws");
if (wsParam) {
  localStorage.setItem(STORAGE_KEY, wsParam);
  conn.disconnect();
  conn.connect(wsParam);
  // Clean URL so refresh doesn't re-trigger
  history.replaceState({}, "", location.pathname);
}
