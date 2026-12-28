import { readFileSync } from "node:fs";
import { defineConfig, type Plugin } from "vite";
import react from "@vitejs/plugin-react";
import { buildCommit, extensionVersion } from "./build-info.ts";

// The Brief4you Chrome extension (side panel + background + YouTube button), built into dist-extension/.
// Two passes (see package.json): the side panel and background as modules, then the YouTube content script
// as one classic script (EXT_PART=content), because Chrome can't load modules as content scripts.

// The server the extension talks to. Override with VITE_EXTENSION_BACKEND=http://localhost:8000 to test locally.
const backend = (process.env.VITE_EXTENSION_BACKEND || "https://links-app-m5g7.onrender.com").replace(/\/+$/, "");
const contentPass = process.env.EXT_PART === "content";
const storeBuild = process.env.EXT_STORE === "1";

// Version is maintained independently in extension/manifest.json (Chrome requires 1–4 numeric parts, e.g. "1.3.2").
const chromeVersion = extensionVersion();

function manifest(): Plugin {
  return {
    name: "brief4you-manifest",
    generateBundle() {
      const raw = readFileSync(new URL("./extension/manifest.json", import.meta.url), "utf8")
        .replace("__BACKEND__", backend);
      let source = raw;
      if (storeBuild) {
        // Chrome Web Store forbids the `key` field (it assigns and signs its own key).
        const parsed = JSON.parse(raw) as Record<string, unknown>;
        delete parsed.key;
        source = `${JSON.stringify(parsed, null, 2)}\n`;
      }
      this.emitFile({ type: "asset", fileName: "manifest.json", source });
    },
  };
}

const define = {
  __BUILD_COMMIT__: JSON.stringify(buildCommit()),
  __APP_VERSION__: JSON.stringify(chromeVersion),
  __BACKEND_URL__: JSON.stringify(backend),
};

export default defineConfig(
  contentPass
    ? {
        root: "extension",
        publicDir: false,
        define,
        build: {
          outDir: "../dist-extension",
          emptyOutDir: false,
          lib: { entry: "src/youtube.ts", formats: ["iife"], name: "brief4youYouTube", fileName: () => "youtube.js" },
        },
      }
    : {
        root: "extension",
        base: "./",
        plugins: [react(), manifest()],
        define,
        build: {
          outDir: "../dist-extension",
          emptyOutDir: true,
          modulePreload: { polyfill: false },
          rollupOptions: {
            input: { sidepanel: "extension/sidepanel.html", background: "extension/src/background.ts" },
            output: { entryFileNames: "[name].js", chunkFileNames: "chunks/[name]-[hash].js", assetFileNames: "assets/[name]-[hash][extname]" },
          },
        },
      },
);
