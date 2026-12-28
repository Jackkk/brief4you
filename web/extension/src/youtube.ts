/*
 * Runs on youtube.com pages. Adds one "Add to Brief4you" button under the video, answers the side panel
 * (current time, jump to a chapter). YouTube changes pages without reloading, so it reacts to
 * "yt-navigate-finish" and watches the page for the place where the button goes. Never more than one button.
 */
import type { AddReply, ExtMessage, TimeReply } from "./session";

const BUTTON_ID = "brief4you-add-button";
const text = (name: string) => chrome.i18n.getMessage(name) || name;

function currentVideoId(): string | null {
  const url = new URL(location.href);
  if (url.pathname === "/watch") return url.searchParams.get("v");
  const match = url.pathname.match(/^\/(shorts|live)\/([^/?#]+)/);
  return match ? match[2] : null;
}

function video(): HTMLVideoElement | null {
  return document.querySelector<HTMLVideoElement>("video.html5-main-video") ?? document.querySelector("video");
}

type State = "idle" | "busy" | "saved" | "error";

function render(button: HTMLButtonElement, state: State, message?: string) {
  button.dataset.state = state;
  button.disabled = state === "busy";
  const label = button.querySelector("span.b4y-label");
  if (label) {
    label.textContent =
      state === "busy" ? text("buttonAdding") : state === "saved" ? text("buttonSaved") : text("buttonAdd");
  }
  button.title = message ?? text("buttonTooltip");
}

function makeButton(): HTMLButtonElement {
  const button = document.createElement("button");
  button.id = BUTTON_ID;
  button.type = "button";
  const icon = document.createElement("img");
  icon.src = chrome.runtime.getURL("icons/icon32.png");
  icon.alt = "";
  const label = document.createElement("span");
  label.className = "b4y-label";
  button.append(icon, label);
  render(button, "idle");
  button.addEventListener("click", () => {
    render(button, "busy");
    const message: ExtMessage = { type: "brief4you:add", url: location.href };
    chrome.runtime.sendMessage(message, (reply?: AddReply) => {
      if (chrome.runtime.lastError || !reply) return render(button, "error", text("buttonError"));
      if (!reply.ok) return render(button, "idle", reply.error);
      render(button, "saved");
    });
  });
  return button;
}

const STYLE = `
#${BUTTON_ID}{display:inline-flex;align-items:center;gap:8px;margin:12px 0 0;padding:0 16px;height:36px;
border:0;border-radius:18px;background:#f2f2f2;color:#0f0f0f;font:500 14px/36px Roboto,Arial,sans-serif;cursor:pointer}
#${BUTTON_ID}:hover{background:#e5e5e5}
#${BUTTON_ID} img{width:20px;height:20px}
#${BUTTON_ID}[data-state=busy]{opacity:.7;cursor:progress}
#${BUTTON_ID}[data-state=saved]{background:#dafbe1;color:#1a7f37}
#${BUTTON_ID}[data-state=error]{background:#ffebe9;color:#cf222e}
html[dark] #${BUTTON_ID}{background:#272727;color:#f1f1f1}
html[dark] #${BUTTON_ID}:hover{background:#3f3f3f}
html[dark] #${BUTTON_ID}[data-state=saved]{background:#12361f;color:#56d364}
`;

let shownFor: string | null = null;

/** Puts the button under the video title once; updates it when another video is opened. */
function ensureButton() {
  const videoId = currentVideoId();
  const existing = document.getElementById(BUTTON_ID) as HTMLButtonElement | null;
  if (!videoId || !location.pathname.startsWith("/watch")) {
    existing?.remove();
    shownFor = null;
    return;
  }
  const anchor = document.querySelector("ytd-watch-metadata #title") ?? document.querySelector("#above-the-fold #title");
  if (!anchor?.parentElement) return; // not drawn yet: the observer calls again
  let button = existing;
  if (!button) {
    if (!document.getElementById(`${BUTTON_ID}-style`)) {
      const style = document.createElement("style");
      style.id = `${BUTTON_ID}-style`;
      style.textContent = STYLE;
      document.head.append(style);
    }
    button = makeButton();
  }
  if (button.previousElementSibling !== anchor) anchor.after(button);
  if (shownFor !== videoId) {
    shownFor = videoId;
    render(button, "idle");
    const target = button;
    const message: ExtMessage = { type: "brief4you:lookup", url: location.href };
    chrome.runtime.sendMessage(message, (reply?: AddReply) => {
      if (!chrome.runtime.lastError && reply?.saved && shownFor === videoId) render(target, "saved");
    });
  }
}

let scheduled = false;
const schedule = () => {
  if (scheduled) return;
  scheduled = true;
  requestAnimationFrame(() => {
    scheduled = false;
    ensureButton();
  });
};

document.addEventListener("yt-navigate-finish", schedule);
new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
schedule();

chrome.runtime.onMessage.addListener((message: ExtMessage, _sender, reply: (r: TimeReply | boolean) => void) => {
  if (message.type === "brief4you:time") {
    reply({ seconds: video()?.currentTime ?? 0, videoId: currentVideoId() });
    return false;
  }
  if (message.type === "brief4you:seek") {
    const player = video();
    if (player) {
      player.currentTime = Math.max(0, message.seconds);
      void player.play().catch(() => undefined);
    }
    reply(!!player);
    return false;
  }
  return false;
});
