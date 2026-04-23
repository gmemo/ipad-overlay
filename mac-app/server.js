// Single-port HTTP + WebSocket server. In production, serves the built iPad PWA
// at `/` so the iPad fetches the app *and* opens its websocket from the same
// origin — no mixed-content, no manual pairing, no external hosting.
const fs = require("fs");
const http = require("http");
const path = require("path");
const os = require("os");
const { WebSocketServer } = require("ws");

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".webmanifest": "application/manifest+json; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".txt": "text/plain; charset=utf-8",
  ".map": "application/json; charset=utf-8",
  ".woff": "font/woff",
  ".woff2": "font/woff2"
};

function getLanIP() {
  const ifaces = os.networkInterfaces();
  for (const name of Object.keys(ifaces)) {
    for (const iface of ifaces[name] ?? []) {
      if (iface.family === "IPv4" && !iface.internal) return iface.address;
    }
  }
  return "127.0.0.1";
}

function sendFile(res, absPath) {
  const ext = path.extname(absPath).toLowerCase();
  res.writeHead(200, {
    "Content-Type": MIME[ext] ?? "application/octet-stream",
    "Cache-Control": "no-cache"
  });
  fs.createReadStream(absPath).pipe(res);
}

function sendNotFound(res) {
  res.writeHead(404, { "Content-Type": "text/plain" });
  res.end("Not found");
}

// `pwaDir` may be null — then the HTTP side just returns 404 and only
// the WebSocket half is useful (dev mode where Vite serves the PWA).
function start({ port, pwaDir, onMessage }) {
  const server = http.createServer((req, res) => {
    if (!pwaDir) return sendNotFound(res);

    const reqPath = decodeURIComponent((req.url || "/").split("?")[0]);
    let filePath = path.join(pwaDir, reqPath === "/" ? "/index.html" : reqPath);

    // Block path traversal
    if (!filePath.startsWith(pwaDir)) return sendNotFound(res);

    fs.stat(filePath, (err, stat) => {
      if (err || !stat.isFile()) {
        // SPA-style fallback to index.html for unknown routes
        const fallback = path.join(pwaDir, "index.html");
        fs.stat(fallback, (err2) => (err2 ? sendNotFound(res) : sendFile(res, fallback)));
        return;
      }
      sendFile(res, filePath);
    });
  });

  const wss = new WebSocketServer({ server });
  const clients = new Set();

  wss.on("connection", (ws) => {
    clients.add(ws);
    ws.on("close", () => clients.delete(ws));
    ws.on("message", (data) => {
      try {
        const msg = JSON.parse(data.toString());
        onMessage(msg);
      } catch {}
    });
  });

  server.listen(port, "0.0.0.0");

  return {
    url: `http://${getLanIP()}:${port}`,
    sendToClients: (msg) => {
      const payload = JSON.stringify(msg);
      for (const c of clients) if (c.readyState === 1) c.send(payload);
    }
  };
}

module.exports = { start };
