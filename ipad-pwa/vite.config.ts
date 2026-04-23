import { defineConfig } from "vite";
import { VitePWA } from "vite-plugin-pwa";

export default defineConfig({
  plugins: [
    VitePWA({
      registerType: "autoUpdate",
      manifest: {
        name: "iPad Overlay",
        short_name: "Overlay",
        description: "Pencil canvas that streams strokes to a Mac overlay",
        theme_color: "#111111",
        background_color: "#111111",
        display: "fullscreen",
        orientation: "any",
        start_url: "/",
        icons: []
      }
    })
  ],
  server: {
    host: "0.0.0.0",
    port: 5173
  }
});
