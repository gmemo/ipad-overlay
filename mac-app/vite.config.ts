import { defineConfig } from "vite";
import { resolve } from "path";

export default defineConfig({
  root: "renderer",
  base: "./",
  server: {
    port: 5174,
    strictPort: true
  },
  build: {
    outDir: resolve(__dirname, "dist-renderer"),
    emptyOutDir: true
  }
});
