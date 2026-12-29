import { apiUrl, tokenStore } from "./api";

export type SyncDomain = "links" | "projects" | "rss" | "podcasts" | "queue" | "messages" | "me" | "texts";

const VALID_DOMAINS = new Set<SyncDomain>(["links", "projects", "rss", "podcasts", "queue", "messages", "me", "texts"]);
const BACKOFF_MS = [1000, 2000, 5000, 10000, 30000];
const COALESCE_MS = 250;
const ACTIVITY_THROTTLE_MS = 10_000;

export interface ConnectEventsOptions {
  /** Called with deduplicated domain names after a 250ms coalesce window. */
  onDomains: (domains: SyncDomain[]) => void;
  /** Called if `/api/events` returns HTTP 401; stops reconnecting. */
  onUnauthorized?: () => void;
  /** Called after reconnecting from a drop, tab visibility restore, or idle wake-up. */
  onReconnect?: () => void;
  /** Close the SSE stream after this much inactivity so Render free tier can sleep (default 5 min; 0 disables). */
  idleTimeoutMs?: number;
}

/**
 * Connects to `GET /api/events` using `fetch()` streaming so we keep our existing
 * `Authorization: Bearer <token>` auth without URL query tokens.
 *
 * Automatically pauses when the document is hidden or idle (so Render free tier can sleep)
 * and reconnects with a catch-up notification when the user returns.
 */
export function connectEvents(options: ConnectEventsOptions): () => void {
  const { onDomains, onUnauthorized, onReconnect, idleTimeoutMs = 5 * 60 * 1000 } = options;

  let stopped = false;
  let paused = false;
  let hasConnectedOnce = false;
  let backoffIdx = 0;
  let controller: AbortController | null = null;
  let reconnectTimer: number | undefined;
  let idleTimer: number | undefined;
  let coalesceTimer: number | undefined;
  let lastActivityReset = 0;
  const pendingDomains = new Set<SyncDomain>();

  const flushDomains = () => {
    coalesceTimer = undefined;
    if (stopped || pendingDomains.size === 0) return;
    const batch = Array.from(pendingDomains);
    pendingDomains.clear();
    onDomains(batch);
  };

  const queueDomains = (domains: unknown) => {
    if (!Array.isArray(domains)) return;
    let added = false;
    for (const d of domains) {
      if (typeof d === "string" && VALID_DOMAINS.has(d as SyncDomain)) {
        pendingDomains.add(d as SyncDomain);
        added = true;
      }
    }
    if (added && coalesceTimer === undefined) {
      coalesceTimer = window.setTimeout(flushDomains, COALESCE_MS);
    }
  };

  const clearReconnect = () => {
    if (reconnectTimer !== undefined) {
      window.clearTimeout(reconnectTimer);
      reconnectTimer = undefined;
    }
  };

  const abortCurrent = () => {
    if (controller) {
      controller.abort();
      controller = null;
    }
  };

  const scheduleReconnect = () => {
    if (stopped || paused || document.hidden) return;
    clearReconnect();
    const delay = BACKOFF_MS[Math.min(backoffIdx, BACKOFF_MS.length - 1)];
    backoffIdx = Math.min(backoffIdx + 1, BACKOFF_MS.length - 1);
    reconnectTimer = window.setTimeout(() => {
      reconnectTimer = undefined;
      void openStream();
    }, delay);
  };

  const processFrame = (rawFrame: string) => {
    let eventName = "message";
    const dataLines: string[] = [];
    for (const line of rawFrame.split(/\r?\n/)) {
      if (!line || line.startsWith(":")) continue;
      if (line.startsWith("event:")) {
        eventName = line.slice(6).trim();
      } else if (line.startsWith("data:")) {
        dataLines.push(line.slice(5).trimStart());
      }
    }
    if (eventName === "connected") {
      const wasReconnect = hasConnectedOnce;
      hasConnectedOnce = true;
      backoffIdx = 0;
      if (wasReconnect) onReconnect?.();
      return;
    }
    if (eventName === "change" && dataLines.length > 0) {
      try {
        const parsed = JSON.parse(dataLines.join("\n")) as { domains?: unknown };
        queueDomains(parsed.domains);
      } catch {
        // ignore malformed frame
      }
    }
  };

  const openStream = async () => {
    if (stopped || paused || document.hidden) return;
    const token = tokenStore.get();
    if (!token) return;

    abortCurrent();
    const ac = new AbortController();
    controller = ac;

    try {
      const res = await fetch(apiUrl("/api/events"), {
        method: "GET",
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "text/event-stream",
        },
        cache: "no-store",
        signal: ac.signal,
      });

      if (res.status === 401) {
        stopped = true;
        onUnauthorized?.();
        return;
      }
      if (!res.ok || !res.body) {
        scheduleReconnect();
        return;
      }

      const reader = res.body.getReader();
      const decoder = new TextDecoder("utf-8");
      let buffer = "";

      while (!stopped && !paused && !ac.signal.aborted) {
        const { value, done } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });
        // Split complete SSE frames separated by blank lines (\n\n or \r\n\r\n).
        let boundary = buffer.search(/\r?\n\r?\n/);
        while (boundary !== -1) {
          const frame = buffer.slice(0, boundary);
          const sepMatch = buffer.slice(boundary).match(/^\r?\n\r?\n/);
          buffer = buffer.slice(boundary + (sepMatch ? sepMatch[0].length : 2));
          if (frame.trim()) processFrame(frame);
          boundary = buffer.search(/\r?\n\r?\n/);
        }
      }
    } catch {
      // AbortError or network drop — handled below
    } finally {
      if (controller === ac) controller = null;
      if (!stopped && !paused && !document.hidden) {
        scheduleReconnect();
      }
    }
  };

  const armIdleTimer = () => {
    if (idleTimeoutMs <= 0) return;
    if (idleTimer !== undefined) window.clearTimeout(idleTimer);
    idleTimer = window.setTimeout(() => {
      idleTimer = undefined;
      if (stopped) return;
      paused = true;
      clearReconnect();
      abortCurrent();
    }, idleTimeoutMs);
  };

  const resumeIfNeeded = (triggerCatchUp: boolean) => {
    if (stopped || document.hidden) return;
    const wasPaused = paused;
    paused = false;
    armIdleTimer();
    if (!controller && reconnectTimer === undefined) {
      if (triggerCatchUp && (wasPaused || hasConnectedOnce)) {
        onReconnect?.();
      }
      void openStream();
    }
  };

  const onVisibilityChange = () => {
    if (document.hidden) {
      clearReconnect();
      abortCurrent();
    } else {
      resumeIfNeeded(true);
    }
  };

  const onActivity = () => {
    if (stopped) return;
    const now = Date.now();
    if (paused) {
      lastActivityReset = now;
      resumeIfNeeded(true);
      return;
    }
    if (now - lastActivityReset >= ACTIVITY_THROTTLE_MS) {
      lastActivityReset = now;
      armIdleTimer();
    }
  };

  document.addEventListener("visibilitychange", onVisibilityChange);
  if (idleTimeoutMs > 0) {
    window.addEventListener("pointerdown", onActivity, { passive: true });
    window.addEventListener("keydown", onActivity, { passive: true });
    window.addEventListener("scroll", onActivity, { passive: true });
    window.addEventListener("touchstart", onActivity, { passive: true });
  }

  if (!document.hidden) {
    armIdleTimer();
    void openStream();
  }

  return () => {
    stopped = true;
    clearReconnect();
    if (idleTimer !== undefined) window.clearTimeout(idleTimer);
    if (coalesceTimer !== undefined) window.clearTimeout(coalesceTimer);
    abortCurrent();
    document.removeEventListener("visibilitychange", onVisibilityChange);
    if (idleTimeoutMs > 0) {
      window.removeEventListener("pointerdown", onActivity);
      window.removeEventListener("keydown", onActivity);
      window.removeEventListener("scroll", onActivity);
      window.removeEventListener("touchstart", onActivity);
    }
  };
}
