import { execSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// The commit this page was built from: Render sets RENDER_GIT_COMMIT during the build; locally we ask git.
function buildCommit(): string {
  const fromRender = (process.env.RENDER_GIT_COMMIT ?? "").trim().toLowerCase();
  if (/^[0-9a-f]{7,64}$/.test(fromRender)) return fromRender;
  try {
    const head = execSync("git rev-parse HEAD", { stdio: ["ignore", "pipe", "ignore"] }).toString().trim().toLowerCase();
    if (/^[0-9a-f]{7,64}$/.test(head)) return head;
  } catch {
    // no git here
  }
  return "unknown";
}

// The human-friendly number, from the VERSION file at the repository root.
function appVersion(): string {
  try {
    const text = readFileSync(new URL("../VERSION", import.meta.url), "utf8").trim();
    return /^[0-9A-Za-z.+-]{1,32}$/.test(text) ? text : "unknown";
  } catch {
    return "unknown";
  }
}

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
