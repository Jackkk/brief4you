import { execSync } from "node:child_process";
import { readFileSync } from "node:fs";

// The commit this page was built from: Render sets RENDER_GIT_COMMIT during the build; locally we ask git.
export function buildCommit(): string {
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

// The human-friendly number for Web + Backend, from the VERSION file at the repository root.
export function appVersion(): string {
  try {
    const text = readFileSync(new URL("../VERSION", import.meta.url), "utf8").trim();
    return /^[0-9A-Za-z.+-]{1,32}$/.test(text) ? text : "unknown";
  } catch {
    return "unknown";
  }
}

// The independent Chrome extension version, from web/extension/manifest.json.
export function extensionVersion(): string {
  try {
    const parsed = JSON.parse(readFileSync(new URL("./extension/manifest.json", import.meta.url), "utf8")) as {
      version?: unknown;
    };
    const version = typeof parsed.version === "string" ? parsed.version.trim() : "";
    return /^\d+(\.\d+){0,3}$/.test(version) ? version : "0.0.0";
  } catch {
    return "0.0.0";
  }
}
