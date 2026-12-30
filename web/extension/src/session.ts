import { ApiError, configureApi, documentsApi, linksApi } from "../../src/api";
import type { Chapters, Link } from "../../src/types";

/** The Brief4you server (set VITE_EXTENSION_BACKEND when building to use another one). */
export const BACKEND_URL = __BACKEND_URL__;

const TOKEN_KEY = "brief4youToken";

// Only the Brief4you app token is kept (chrome.storage.local, this browser only). Never a Google password.
let token: string | null = null;
let listening = false;

/** Call once before any API call: reads the saved token and keeps it in sync with the other extension pages. */
export async function startSession(): Promise<void> {
  configureApi({
    baseUrl: BACKEND_URL,
    tokens: {
      get: () => token,
      set: (value) => {
        token = value;
        void chrome.storage.local.set({ [TOKEN_KEY]: value });
      },
      clear: () => {
        token = null;
        void chrome.storage.local.remove(TOKEN_KEY);
      },
    },
  });
  const saved = await chrome.storage.local.get(TOKEN_KEY);
  token = typeof saved[TOKEN_KEY] === "string" ? (saved[TOKEN_KEY] as string) : null;
  if (!listening) {
    listening = true;
    chrome.storage.onChanged.addListener((changes, area) => {
      if (area !== "local" || !(TOKEN_KEY in changes)) return;
      const value = changes[TOKEN_KEY].newValue;
      token = typeof value === "string" ? value : null;
    });
  }
}

export const isSignedIn = () => token !== null;

/** What kind of page the tab shows. */
export type PageKind = "youtube" | "pdf" | "local-pdf" | "web" | "browser";

export function pageKind(url: string | undefined): PageKind {
  if (!url) return "browser";
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return "browser";
  }
  const isPdfPath = parsed.pathname.toLowerCase().endsWith(".pdf");
  if (parsed.protocol === "file:") return isPdfPath ? "local-pdf" : "browser";
  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") return "browser";
  if (youtubeVideoId(url)) return "youtube";
  return isPdfPath ? "pdf" : "web";
}

const YOUTUBE_HOSTS = new Set(["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"]);
const PATH_PREFIXES = new Set(["shorts", "live", "embed", "v"]);

/** Same rules as the server (backend/app/youtube.py). */
export function youtubeVideoId(url: string): string | null {
  let parsed: URL;
  try {
    parsed = new URL(url.trim());
  } catch {
    return null;
  }
  const host = parsed.hostname.toLowerCase();
  const parts = parsed.pathname.split("/").filter(Boolean);
  let candidate: string | null | undefined = null;
  if (host === "youtu.be") candidate = parts[0];
  else if (YOUTUBE_HOSTS.has(host)) {
    if (parsed.pathname.replace(/\/+$/, "") === "/watch") candidate = parsed.searchParams.get("v");
    else if (parts.length >= 2 && PATH_PREFIXES.has(parts[0])) candidate = parts[1];
  }
  return candidate && /^[A-Za-z0-9_-]{11}$/.test(candidate) ? candidate : null;
}

/** A link to the web app (?link=ID opens that item, ?page=podcasts the podcasts). */
export const webAppUrl = (query = "") => `${BACKEND_URL}/${query ? `?${query}` : ""}`;

/**
 * Saves a YouTube video or a public PDF (the server downloads it safely) and analyses it.
 * Already in the library: returned as it is (nothing is paid twice).
 */
export async function saveUrl(url: string): Promise<{ link: Link; created: boolean }> {
  const existing = await linksApi.lookup(url);
  if (existing) return { link: existing, created: false };
  if (pageKind(url) === "pdf") {
    const link = await documentsApi.fromUrl(url, []);
    return { link: await analyseIfNeeded(link), created: true };
  }
  // A YouTube video is analysed by the server while saving (about 10 s); a web page is just saved.
  return { link: await linksApi.create({ url, project_ids: [] }), created: true };
}

/** A new PDF is analysed right away (the user asked for it by opening or adding it). */
export async function analyseIfNeeded(link: Link): Promise<Link> {
  if (link.source_type !== "pdf" || link.analysis_status !== "none") return link;
  return analyse(link.id);
}

// The items being analysed right now (by the side panel or the right-click menu), for the "Analysing" status.
// Kept in the browser session only: forgotten when Chrome closes.
const BUSY_KEY = "brief4youBusy";

async function setBusy(id: number, busy: boolean): Promise<void> {
  const ids = await busyIds();
  const next = busy ? [...new Set([...ids, id])] : ids.filter((x) => x !== id);
  await chrome.storage.session.set({ [BUSY_KEY]: next });
}

export async function busyIds(): Promise<number[]> {
  const ids = (await chrome.storage.session.get(BUSY_KEY))[BUSY_KEY];
  return Array.isArray(ids) ? ids.filter((x): x is number => typeof x === "number") : [];
}

export const isBusyChange = (changes: Record<string, unknown>, area: string) => area === "session" && BUSY_KEY in changes;

/** Runs the analysis of one item, marked "Analysing" everywhere in the extension meanwhile. */
export async function analyse(id: number): Promise<Link> {
  await setBusy(id, true).catch(() => undefined);
  try {
    return await linksApi.analyze(id);
  } finally {
    await setBusy(id, false).catch(() => undefined);
  }
}

export const needsLogin = (err: unknown) => err instanceof ApiError && err.code === "url_requires_login";

export const errorText = (err: unknown) => (err instanceof Error ? err.message : String(err));

// ---------- Pending / processing items (survive side panel closing) ----------

const PROCESSING_KEY = "brief4youProcessing";

export interface PendingItem {
  url: string;
  projectIds: number[];
  inQueue: boolean;
  startedAt: number;
}

export const canonicalUrlKey = (url: string): string => youtubeVideoId(url) || url.trim();

export async function readAllPending(): Promise<Record<string, PendingItem>> {
  const raw = (await chrome.storage.local.get(PROCESSING_KEY))[PROCESSING_KEY];
  return raw && typeof raw === "object" ? (raw as Record<string, PendingItem>) : {};
}

export async function getPending(url: string): Promise<PendingItem | null> {
  const map = await readAllPending();
  return map[canonicalUrlKey(url)] ?? null;
}

export async function upsertPending(url: string, patch: Partial<Omit<PendingItem, "url">>): Promise<PendingItem> {
  const key = canonicalUrlKey(url);
  const map = await readAllPending();
  const prev = map[key] ?? { url, projectIds: [], inQueue: false, startedAt: Date.now() };
  const next: PendingItem = {
    url,
    projectIds: patch.projectIds ?? prev.projectIds,
    inQueue: patch.inQueue ?? prev.inQueue,
    startedAt: patch.startedAt ?? prev.startedAt,
  };
  map[key] = next;
  await chrome.storage.local.set({ [PROCESSING_KEY]: map });
  return next;
}

export async function clearPending(url: string): Promise<void> {
  const key = canonicalUrlKey(url);
  const map = await readAllPending();
  if (!(key in map)) return;
  delete map[key];
  await chrome.storage.local.set({ [PROCESSING_KEY]: map });
}

export const isProcessingChange = (changes: Record<string, unknown>, area: string) =>
  area === "local" && PROCESSING_KEY in changes;

// ---------- Messages between the side panel, the service worker and the YouTube page ----------

export type ExtMessage =
  | { type: "brief4you:add"; url: string; projectIds?: number[]; inQueue?: boolean; openPanel?: boolean } // YouTube card or side panel → service worker
  | { type: "brief4you:reanalyze"; linkId: number; url: string } // YouTube card → service worker (retry analysis)
  | { type: "brief4you:pending-update"; url: string; projectIds: number[]; inQueue: boolean } // side panel → service worker
  | { type: "brief4you:lookup"; url: string } // YouTube card → service worker (already saved? + brief & chapters)
  | { type: "brief4you:sign-in" } // YouTube card → service worker (runs PKCE sign-in flow)
  | { type: "brief4you:open-panel" } // YouTube card → service worker (opens Chrome side panel)
  | { type: "brief4you:seek"; seconds: number } // side panel → YouTube page
  | { type: "brief4you:time" } // side panel → YouTube page (current time of the video)
  | { type: "brief4you:saved"; linkId: number; url: string; link?: Link; chapters?: Chapters | null; webUrl?: string } // service worker → side panel & YouTube tab
  | { type: "brief4you:auth-changed"; signedIn: boolean }; // service worker → YouTube tabs

export interface AddReply {
  ok: boolean;
  saved?: boolean;
  linkId?: number;
  link?: Link;
  chapters?: Chapters | null;
  webUrl?: string;
  error?: string;
  signedOut?: boolean;
}

export interface TimeReply {
  seconds: number;
  videoId: string | null;
}
