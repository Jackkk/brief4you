import { ApiError, documentsApi, linksApi } from "../../src/api";
import type { Link } from "../../src/types";
import { analyseIfNeeded, type AddReply, type ExtMessage, errorText, isSignedIn, needsLogin, pageKind, saveUrl, startSession, webAppUrl, youtubeVideoId } from "./session";

const MENU_ID = "brief4you-add-link";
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

chrome.runtime.onMessage.addListener((message: ExtMessage, sender, reply: (r: AddReply) => void) => {
  if (message.type === "brief4you:add") {
    const tabId = sender.tab?.id;
    if (tabId !== undefined) chrome.sidePanel.open({ tabId }).catch(() => undefined); // works with the click's gesture
    addFromAnywhere(message.url, tabId).then(reply);
    return true; // answers later
  }
  if (message.type === "brief4you:lookup") {
    void (async () => {
      await ready;
      if (!isSignedIn()) return reply({ ok: true, saved: false, signedOut: true });
      const link = await linksApi.lookup(message.url).catch(() => null);
      reply({ ok: true, saved: !!link, linkId: link?.id });
    })();
    return true;
  }
  return false;
});

/**
 * "Add to Brief4you" from the right-click menu or the button under a YouTube video.
 * YouTube → saved and analysed. Other links → imported as a PDF when the server finds one, else saved as a link.
 */
async function addFromAnywhere(url: string, tabId?: number): Promise<AddReply> {
  await ready;
  if (!isSignedIn()) {
    notify(text("notifySignInTitle"), text("notifySignInText"));
    return { ok: false, signedOut: true, error: text("notifySignInText") };
  }
  await badge(tabId, "…", "#0969da");
  try {
    let result: { link: Link; created: boolean };
    if (youtubeVideoId(url)) result = await saveUrl(url);
    else result = await savePdfOrLink(url);
    await badge(tabId, "✓", "#1a7f37");
    setTimeout(() => void badge(tabId, "", "#1a7f37"), 3000);
    const name = result.link.title || result.link.document?.filename || url;
    notify(text("notifySavedTitle"), result.link.analysis_status === "error"
      ? text("notifySavedWithError", name)
      : text("notifySavedText", name), result.link.id);
    void chrome.runtime.sendMessage({ type: "brief4you:saved", linkId: result.link.id, url } satisfies ExtMessage)
      .catch(() => undefined); // the side panel may be closed
    return { ok: true, saved: true, linkId: result.link.id };
  } catch (err) {
    await badge(tabId, "!", "#cf222e");
    setTimeout(() => void badge(tabId, "", "#cf222e"), 5000);
    const message = needsLogin(err) ? text("notifyLoginPdf") : errorText(err);
    notify(text("notifyErrorTitle"), message);
    return { ok: false, error: message };
  }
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
