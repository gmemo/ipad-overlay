const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("overlay", {
  onMessage: (fn) => {
    const handler = (_e, msg) => fn(msg);
    ipcRenderer.on("ws-message", handler);
    return () => ipcRenderer.off("ws-message", handler);
  },
  onModeChange: (fn) => {
    const handler = (_e, mode) => fn(mode);
    ipcRenderer.on("mode", handler);
    return () => ipcRenderer.off("mode", handler);
  },
  onShowPair: (fn) => {
    const handler = () => fn();
    ipcRenderer.on("show-pair", handler);
    return () => ipcRenderer.off("show-pair", handler);
  },
  getMode: () => ipcRenderer.invoke("get-mode"),
  toggleMode: () => ipcRenderer.send("toggle-mode"),
  getPairInfo: () => ipcRenderer.invoke("get-pair-info")
});
