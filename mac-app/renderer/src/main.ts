import { OverlayCanvas } from "./overlay";

declare global {
  interface Window {
    overlay: {
      onMessage: (fn: (msg: any) => void) => () => void;
      onModeChange: (fn: (mode: "edit" | "draw") => void) => () => void;
      onShowPair: (fn: () => void) => () => void;
      getMode: () => Promise<"edit" | "draw">;
      toggleMode: () => void;
      getPairInfo: () => Promise<{ url: string; qr: string }>;
    };
  }
}

const canvas = document.getElementById("canvas") as HTMLCanvasElement;
const frame = document.getElementById("frame") as HTMLDivElement;
const overlay = new OverlayCanvas(canvas);

window.overlay.onMessage((msg) => {
  if (msg.type !== "stroke_point") console.log("[renderer] recv:", msg.type, msg);
  overlay.handle(msg);
});

const toastEl = document.getElementById("toast") as HTMLDivElement;
let toastTimer: number | null = null;
function showToast(msg: string, ms = 2200) {
  toastEl.textContent = msg;
  toastEl.classList.add("show");
  if (toastTimer) window.clearTimeout(toastTimer);
  toastTimer = window.setTimeout(() => toastEl.classList.remove("show"), ms);
}

window.overlay.onModeChange((mode) => {
  frame.dataset.mode = mode;
  if (mode === "draw") {
    showToast("Draw mode — press ⌘⇧E to unlock\nor use menu: Overlay → Toggle");
  }
});

window.overlay.getMode().then((mode) => {
  frame.dataset.mode = mode;
});

document.getElementById("toggle-mode")!.addEventListener("click", () => {
  window.overlay.toggleMode();
});

document.getElementById("clear")!.addEventListener("click", () => {
  overlay.handle({ type: "clear" });
});

document.getElementById("undo")!.addEventListener("click", () => {
  overlay.handle({ type: "undo" });
});

const pairDialog = document.getElementById("pair") as HTMLDialogElement;
const qrImg = document.getElementById("qr") as HTMLImageElement;
const pairUrlEl = document.getElementById("pair-url") as HTMLDivElement;

async function openPairDialog() {
  const { url, qr } = await window.overlay.getPairInfo();
  qrImg.src = qr;
  pairUrlEl.textContent = url;
  pairDialog.showModal();
}

document.getElementById("show-pair")!.addEventListener("click", openPairDialog);
window.overlay.onShowPair(openPairDialog);
