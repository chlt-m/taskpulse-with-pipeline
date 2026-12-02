import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      "/api/v1/tasks": "http://localhost:8000",
      "/api/v1/summary": "http://localhost:8001",
    },
  },
});
