import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Bun-first toolchain (ADR-0002): dev server and build run under the Bun
// runtime via `bun --bun vite`; no Node.js required.
export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      "/api": "http://localhost:3000",
      "/health": "http://localhost:3000",
      "/embed.js": "http://localhost:3000",
    },
  },
  build: {
    outDir: "dist",
    assetsDir: "assets",
  },
});
