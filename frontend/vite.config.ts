import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { appVersion, buildCommit } from "./build-info.ts";

// During `npm run dev`, forward API calls to the FastAPI server on port 8000.
export default defineConfig({
  plugins: [react()],
  define: {
    __BUILD_COMMIT__: JSON.stringify(buildCommit()),
    __APP_VERSION__: JSON.stringify(appVersion()),
  },
  server: {
    proxy: {
      "/api": "http://localhost:8000",
      "/health": "http://localhost:8000",
    },
  },
});
