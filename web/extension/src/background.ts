import { ApiError, chaptersApi, documentsApi, linksApi, podcastQueueApi } from "../../src/api";
import type { Chapters, Link } from "../../src/types";
import { signIn } from "./auth";
import {
  analyse,
  analyseIfNeeded,
  canonicalUrlKey,
  clearPending,
  getPending,
  type AddReply,
  type ExtMessage,
  errorText,
  isSignedIn,
  needsLogin,
  pageKind,
  saveUrl,
  startSession,
  upsertPending,
  webAppUrl,
  youtubeVideoId,
} from "./session";

const MENU_ID = "brief4you-add-link";
const inFlight = new Map<string, Promise<AddReply>>();
const ready = startSession();
const text = (name: string, ...subs: string[]) => chrome.i18n.getMessage(name, subs) || name;

// The toolbar icon opens the side panel (no popup).
chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true }).catch(() => undefined);

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: MENU_ID, title: text("contextAdd"), contexts: ["link"] });
  });
});

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId !== MENU_ID || !info.linkUrl) return;
  if (tab?.id !== undefined) chrome.sidePanel.open({ tabId: tab.id }).catch(() => undefined);
  void addFromAnywhere(info.linkUrl, tab?.id);
});

// Broadcast auth changes (sign-in / sign-out from anywhere) to open YouTube tabs.
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== "local" || !("brief4youToken" in changes)) return;
  const signedIn = typeof changes.brief4youToken.newValue === "string";
  void broadcastToYouTube({ type: "brief4you:auth-changed", signedIn });
});

async function broadcastToYouTube(message: ExtMessage) {
  const tabs = await chrome.tabs.query({ url: ["https://www.youtube.com/*", "https://m.youtube.com/*"] }).catch(() => []);
  for (const tab of tabs) {
    if (tab.id !== undefined) {
      void chrome.tabs.sendMessage(tab.id, message).catch(() => undefined);
    }
  }
}

async function fetchChaptersSafe(link: Link): Promise<Chapters | null> {
  if (link.source_type !== "youtube" && !link.video_id) return null;
  return chaptersApi.get(link.id).catch(() => null);
}

chrome.runtime.onMessage.addListener((message: ExtMessage, sender, reply: (r: AddReply) => void) => {
  if (message.type === "brief4you:add") {
    const tabId = sender.tab?.id;
    if (message.openPanel && tabId !== undefined) {
      chrome.sidePanel.open({ tabId }).catch(() => undefined); // works with the click's gesture
    }
    addFromAnywhere(message.url, tabId, message.projectIds, message.inQueue).then(reply);
    return true; // answers later
  }
  if (message.type === "brief4you:reanalyze") {
    void (async () => {
      await ready;
      if (!isSignedIn()) return reply({ ok: false, signedOut: true, error: text("notifySignInText") });
      try {
        const updated = await analyse(message.linkId);
        const chapters = await fetchChaptersSafe(updated);
        const linkWebUrl = webAppUrl(`link=${updated.id}`);
        const savedMessage: ExtMessage = {
          type: "brief4you:saved",
          linkId: updated.id,
          url: message.url,
          link: updated,
          chapters,
          webUrl: linkWebUrl,
        };
        void chrome.runtime.sendMessage(savedMessage).catch(() => undefined);
        void broadcastToYouTube(savedMessage);
        reply({ ok: true, saved: true, linkId: updated.id, link: updated, chapters, webUrl: linkWebUrl });
      } catch (err) {
        reply({ ok: false, error: errorText(err) });
      }
    })();
    return true;
  }
  if (message.type === "brief4you:open-panel") {
    const tabId = sender.tab?.id;
    if (tabId !== undefined) {
      chrome.sidePanel.open({ tabId }).catch(() => undefined);
    }
    reply({ ok: true });
    return false;
  }
  if (message.type === "brief4you:sign-in") {
    void (async () => {
      await ready;
      try {
        await signIn();
        reply({ ok: true });
      } catch (err) {
        reply({ ok: false, error: errorText(err) });
      }
    })();
    return true;
  }
  if (message.type === "brief4you:pending-update") {
    void upsertPending(message.url, { projectIds: message.projectIds, inQueue: message.inQueue }).then(() =>
      reply({ ok: true }),
    );
    return true;
  }
  if (message.type === "brief4you:lookup") {
    void (async () => {
      await ready;
      if (!isSignedIn()) return reply({ ok: true, saved: false, signedOut: true });
      const link = await linksApi.lookup(message.url).catch(() => null);
      const chapters = link ? await fetchChaptersSafe(link) : null;
      reply({
        ok: true,
        saved: !!link,
        linkId: link?.id,
        link: link ?? undefined,
        chapters,
        webUrl: link ? webAppUrl(`link=${link.id}`) : undefined,
      });
    })();
    return true;
  }
  return false;
});

/**
 * "Add to Brief4you" / "Make my Brief" from the right-click menu, the YouTube button, or the side panel.
 * Persists pending project/podcast selections in chrome.storage.local so they are ALWAYS applied even if
 * the side panel is closed before analysis completes.
 */
async function addFromAnywhere(
  url: string,
  tabId?: number,
  initialProjectIds?: number[],
  initialInQueue?: boolean,
): Promise<AddReply> {
  await ready;
  if (!isSignedIn()) {
    notify(text("notifySignInTitle"), text("notifySignInText"));
    return { ok: false, signedOut: true, error: text("notifySignInText") };
  }
  const existingPending = await getPending(url);
  await upsertPending(url, {
    projectIds: initialProjectIds ?? existingPending?.projectIds ?? [],
    inQueue: initialInQueue ?? existingPending?.inQueue ?? false,
    startedAt: existingPending?.startedAt ?? Date.now(),
  });
  const key = canonicalUrlKey(url);
  const running = inFlight.get(key);
  if (running) return running; // already processing this video/page: wait for the same request

  const task = (async (): Promise<AddReply> => {
    await badge(tabId, "…", "#0969da");
    try {
      let result: { link: Link; created: boolean };
      if (youtubeVideoId(url)) result = await saveUrl(url);
      else result = await savePdfOrLink(url);

      // Apply the LATEST pending project/podcast choices saved while processing was in flight.
      const latestPending = await getPending(url);
      let finalLink = result.link;
      if (latestPending) {
        if (latestPending.projectIds.length > 0) {
          const merged = Array.from(new Set([...finalLink.project_ids, ...latestPending.projectIds]));
          finalLink = await linksApi.setProjects(finalLink.id, merged).catch(() => finalLink);
        }
        if (latestPending.inQueue) {
          await podcastQueueApi.add([finalLink.id]).catch(() => undefined);
        }
      }
      await clearPending(url);

      await badge(tabId, "✓", "#1a7f37");
      setTimeout(() => void badge(tabId, "", "#1a7f37"), 3000);
      const name = finalLink.title || finalLink.document?.filename || url;
      notify(text("notifySavedTitle"), finalLink.analysis_status === "error"
        ? text("notifySavedWithError", name)
        : text("notifySavedText", name), finalLink.id);
      const linkWebUrl = webAppUrl(`link=${finalLink.id}`);
      const chapters = await fetchChaptersSafe(finalLink);
      const savedMessage: ExtMessage = {
        type: "brief4you:saved",
        linkId: finalLink.id,
        url,
        link: finalLink,
        chapters,
        webUrl: linkWebUrl,
      };
      void chrome.runtime.sendMessage(savedMessage).catch(() => undefined); // the side panel may be closed
      void broadcastToYouTube(savedMessage);
      return { ok: true, saved: true, linkId: finalLink.id, link: finalLink, chapters, webUrl: linkWebUrl };
    } catch (err) {
      await clearPending(url);
      await badge(tabId, "!", "#cf222e");
      setTimeout(() => void badge(tabId, "", "#cf222e"), 5000);
      const message = needsLogin(err) ? text("notifyLoginPdf") : errorText(err);
      notify(text("notifyErrorTitle"), message);
      return { ok: false, error: message };
    } finally {
      inFlight.delete(key);
    }
  })();

  inFlight.set(key, task);
  return task;
}

async function savePdfOrLink(url: string): Promise<{ link: Link; created: boolean }> {
  const existing = await linksApi.lookup(url);
  if (existing) return { link: existing, created: false };
  try {
    const link = await documentsApi.fromUrl(url, []);
    return { link: await analyseIfNeeded(link), created: true };
  } catch (err) {
    // Not a PDF (an ordinary web page, maybe behind a login): keep it as a simple link, like the web app does.
    // A login-protected *.pdf is not saved as a link: the side panel imports it with the user's OK.
    const plainPage = err instanceof ApiError && err.code === "url_not_pdf";
    if (plainPage || (needsLogin(err) && pageKind(url) !== "pdf")) {
      return { link: await linksApi.create({ url, project_ids: [] }), created: true };
    }
    throw err;
  }
}

async function badge(tabId: number | undefined, label: string, color: string) {
  const target = tabId === undefined ? {} : { tabId };
  await chrome.action.setBadgeBackgroundColor({ ...target, color }).catch(() => undefined);
  await chrome.action.setBadgeText({ ...target, text: label }).catch(() => undefined);
}

function notify(title: string, message: string, linkId?: number) {
  const id = linkId ? `brief4you-link-${linkId}` : `brief4you-${Date.now()}`;
  chrome.notifications.create(id, {
    type: "basic",
    iconUrl: chrome.runtime.getURL("icons/icon128.png"),
    title,
    message,
    priority: 0,
  });
}

// Clicking a "saved" notification opens the item in the web app.
chrome.notifications.onClicked.addListener((id) => {
  const match = id.match(/^brief4you-link-(\d+)$/);
  if (match) void chrome.tabs.create({ url: webAppUrl(`link=${match[1]}`) });
  chrome.notifications.clear(id);
});
