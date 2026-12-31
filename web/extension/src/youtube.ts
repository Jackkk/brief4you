/*
 * Runs on youtube.com pages. Adds one "Add to Brief4you" button under the video, answers the side panel
 * (current time, jump to a chapter). YouTube changes pages without reloading, so it reacts to
 * "yt-navigate-finish" and watches the page for the place where the button goes. Never more than one button.
 */
import type { AddReply, ExtMessage, TimeReply } from "./session";

const BUTTON_ID = "brief4you-add-button";
const TITLE_ROW_CLASS = "b4y-title-row";
const text = (name: string) => chrome.i18n.getMessage(name) || name;

const ARTISAN_MOVES = ["wave", "blink", "tilt", "hop", "spark", "glance"] as const;
type ArtisanMove = (typeof ARTISAN_MOVES)[number];

const ARTISAN_SVG = `
<svg class="b4y-artisan" viewBox="0 0 64 64" width="24" height="24" fill="none" aria-hidden="true">
  <circle cx="32" cy="32" r="30" fill="#F3EEFF"/>
  <ellipse cx="32" cy="53" rx="14" ry="3" fill="#5722B8" opacity="0.16"/>
  <g class="b4y-artisan-body">
    <rect x="21" y="34" width="16" height="15" rx="7" fill="#5722B8"/>
    <ellipse cx="25" cy="50.5" rx="3.3" ry="2.1" fill="#3B1385"/>
    <ellipse cx="33" cy="50.5" rx="3.3" ry="2.1" fill="#3B1385"/>
    <g class="b4y-artisan-head">
      <circle cx="29" cy="24" r="9.5" fill="#5722B8"/>
      <path d="M23 20c2.2-2.5 8.1-2.9 11-0.6" stroke="rgba(255,255,255,0.48)" stroke-width="2.2" stroke-linecap="round"/>
      <g class="b4y-artisan-eyes">
        <circle cx="27.2" cy="24.5" r="1.5" fill="#FFFFFF"/>
        <circle cx="32.2" cy="24.5" r="1.5" fill="#FFFFFF"/>
      </g>
      <path d="M27.2 28.2c1.4 1.3 3.6 1.3 5 0" stroke="#FFFFFF" stroke-width="1.5" stroke-linecap="round"/>
    </g>
    <g class="b4y-artisan-arm">
      <path d="M36 39c3.5-1.5 6.5-3.5 8.5-7" stroke="#5722B8" stroke-width="3.6" stroke-linecap="round"/>
      <circle cx="45" cy="31" r="2.2" fill="#7C4DFF"/>
    </g>
  </g>
  <g class="b4y-artisan-sparks">
    <circle cx="47" cy="18" r="2.6" fill="#7C4DFF"/>
    <circle cx="52" cy="24" r="1.8" fill="#A78BFA"/>
    <circle cx="15" cy="19" r="1.6" fill="#7C4DFF"/>
  </g>
</svg>
`;

let moveTimer: number | null = null;
let moveResetTimer: number | null = null;
let lastMove: ArtisanMove | null = null;

function stopArtisanLoop() {
  if (moveTimer !== null) {
    window.clearTimeout(moveTimer);
    moveTimer = null;
  }
  if (moveResetTimer !== null) {
    window.clearTimeout(moveResetTimer);
    moveResetTimer = null;
  }
}

function scheduleArtisanMove(button: HTMLButtonElement) {
  stopArtisanLoop();
  if (document.hidden || !button.isConnected) return;
  const delay = 3500 + Math.round(Math.random() * 4500);
  moveTimer = window.setTimeout(() => {
    moveTimer = null;
    if (document.hidden || !button.isConnected) return;
    if (button.dataset.state === "idle") {
      const choices = ARTISAN_MOVES.filter((m) => m !== lastMove);
      const next = choices[Math.floor(Math.random() * choices.length)];
      lastMove = next;
      button.dataset.move = next;
      moveResetTimer = window.setTimeout(() => {
        moveResetTimer = null;
        if (button.dataset.move === next) delete button.dataset.move;
        scheduleArtisanMove(button);
      }, 1500);
      return;
    }
    scheduleArtisanMove(button);
  }, delay);
}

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
  if (state !== "idle") delete button.dataset.move;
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
  const iconWrap = document.createElement("span");
  iconWrap.className = "b4y-artisan-wrap";
  iconWrap.innerHTML = ARTISAN_SVG;
  const label = document.createElement("span");
  label.className = "b4y-label";
  button.append(iconWrap, label);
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
.${TITLE_ROW_CLASS}{
  display:flex!important;
  flex-wrap:nowrap!important;
  align-items:flex-start!important;
  gap:10px!important;
}
.${TITLE_ROW_CLASS}>h1{
  flex:0 1 auto!important;
  min-width:0!important;
  margin:0!important;
}
#${BUTTON_ID}{
  display:inline-flex;
  align-items:center;
  gap:8px;
  flex:0 0 auto;
  margin:0;
  padding:0 14px 0 6px;
  height:34px;
  border:0;
  border-radius:999px;
  background:#5722B8;
  color:#FFFFFF;
  font:600 13.5px/34px Roboto,Inter,Arial,sans-serif;
  letter-spacing:-0.01em;
  white-space:nowrap;
  cursor:pointer;
  box-shadow:0 2px 8px rgba(87,34,184,0.28);
  transition:background 180ms cubic-bezier(0.22,1,0.36,1),transform 120ms cubic-bezier(0.22,1,0.36,1),box-shadow 180ms cubic-bezier(0.22,1,0.36,1);
}
#${BUTTON_ID}:hover{
  background:#461999;
  box-shadow:0 3px 12px rgba(87,34,184,0.38);
}
#${BUTTON_ID}:active{transform:scale(0.97)}
#${BUTTON_ID}:focus-visible{outline:2px solid #7C4DFF;outline-offset:2px}
#${BUTTON_ID}[data-state=busy]{opacity:0.92;cursor:progress}
#${BUTTON_ID}[data-state=saved]{background:#15803D;color:#FFFFFF;box-shadow:0 2px 8px rgba(21,128,61,0.25)}
#${BUTTON_ID}[data-state=saved]:hover{background:#166534}
#${BUTTON_ID}[data-state=error]{background:#CF222E;color:#FFFFFF;box-shadow:0 2px 8px rgba(207,34,46,0.25)}
html[dark] #${BUTTON_ID}{background:#5722B8;color:#FFFFFF;box-shadow:0 2px 10px rgba(124,77,255,0.32)}
html[dark] #${BUTTON_ID}:hover{background:#6D28D9}
html[dark] #${BUTTON_ID}[data-state=saved]{background:#15803D;color:#FFFFFF}
html[dark] #${BUTTON_ID}[data-state=error]{background:#CF222E;color:#FFFFFF}

#${BUTTON_ID} .b4y-artisan-wrap{
  display:inline-flex;
  align-items:center;
  justify-content:center;
  width:24px;
  height:24px;
  border-radius:999px;
  flex:0 0 24px;
  overflow:visible;
}
#${BUTTON_ID} .b4y-artisan{display:block;overflow:visible}
#${BUTTON_ID} .b4y-artisan-body{
  transform-origin:30px 50px;
  animation:b4y-breathe 3.6s ease-in-out infinite;
}
#${BUTTON_ID} .b4y-artisan-head{transform-origin:29px 32px}
#${BUTTON_ID} .b4y-artisan-eyes{transform-origin:29.7px 24.5px}
#${BUTTON_ID} .b4y-artisan-arm{transform-origin:36px 39px}
#${BUTTON_ID} .b4y-artisan-sparks{opacity:0;transform-origin:32px 24px}

#${BUTTON_ID}[data-move=wave] .b4y-artisan-arm{animation:b4y-wave 1.15s ease-in-out}
#${BUTTON_ID}[data-move=blink] .b4y-artisan-eyes{animation:b4y-blink 0.9s ease-in-out}
#${BUTTON_ID}[data-move=tilt] .b4y-artisan-head{animation:b4y-tilt 1.25s ease-in-out}
#${BUTTON_ID}[data-move=hop] .b4y-artisan-body{animation:b4y-hop 0.85s cubic-bezier(0.22,1,0.36,1)}
#${BUTTON_ID}[data-move=spark] .b4y-artisan-sparks{animation:b4y-spark 1.2s ease-out}
#${BUTTON_ID}[data-move=glance] .b4y-artisan-eyes{animation:b4y-glance 1.3s ease-in-out}

#${BUTTON_ID}[data-state=busy] .b4y-artisan-body{animation:b4y-busy-bob 0.85s ease-in-out infinite}
#${BUTTON_ID}[data-state=busy] .b4y-artisan-sparks{animation:b4y-spark 1.1s ease-out infinite}
#${BUTTON_ID}:hover .b4y-artisan-arm{animation:b4y-wave 0.9s ease-in-out}

@keyframes b4y-breathe{
  0%,100%{transform:translateY(0)}
  50%{transform:translateY(-1px)}
}
@keyframes b4y-busy-bob{
  0%,100%{transform:translateY(0) rotate(0deg)}
  50%{transform:translateY(-2.4px) rotate(-3deg)}
}
@keyframes b4y-wave{
  0%,100%{transform:rotate(0deg)}
  20%{transform:rotate(-24deg)}
  42%{transform:rotate(12deg)}
  64%{transform:rotate(-20deg)}
  82%{transform:rotate(8deg)}
}
@keyframes b4y-blink{
  0%,35%,55%,100%{transform:scaleY(1)}
  42%,48%{transform:scaleY(0.15)}
}
@keyframes b4y-tilt{
  0%,100%{transform:rotate(0deg)}
  30%{transform:rotate(-11deg)}
  70%{transform:rotate(9deg)}
}
@keyframes b4y-hop{
  0%,100%{transform:translateY(0)}
  30%{transform:translateY(-4.5px)}
  55%{transform:translateY(0)}
  75%{transform:translateY(-2px)}
}
@keyframes b4y-spark{
  0%{opacity:0;transform:scale(0.5) translateY(3px)}
  30%{opacity:1;transform:scale(1.12) translateY(-1px)}
  100%{opacity:0;transform:scale(0.85) translateY(-5px)}
}
@keyframes b4y-glance{
  0%,100%{transform:translateX(0)}
  28%,65%{transform:translateX(2.4px)}
}
@media (prefers-reduced-motion: reduce){
  #${BUTTON_ID} .b4y-artisan-body,
  #${BUTTON_ID} .b4y-artisan-head,
  #${BUTTON_ID} .b4y-artisan-eyes,
  #${BUTTON_ID} .b4y-artisan-arm,
  #${BUTTON_ID} .b4y-artisan-sparks{animation:none!important}
}
`;

let shownFor: string | null = null;

/** Puts the button on the video title row right after the title; updates it when another video is opened. */
function ensureButton() {
  const videoId = currentVideoId();
  const existing = document.getElementById(BUTTON_ID) as HTMLButtonElement | null;
  if (!videoId || !location.pathname.startsWith("/watch")) {
    stopArtisanLoop();
    existing?.remove();
    shownFor = null;
    return;
  }
  const anchor = document.querySelector("ytd-watch-metadata #title") ?? document.querySelector("#above-the-fold #title");
  if (!anchor) return; // not drawn yet: the observer calls again
  const heading = anchor.querySelector("h1");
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
  anchor.classList.add(TITLE_ROW_CLASS);
  if (heading) {
    if (button.previousElementSibling !== heading) heading.after(button);
  } else if (button.parentElement !== anchor) {
    anchor.append(button);
  }
  if (moveTimer === null && moveResetTimer === null) scheduleArtisanMove(button);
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

document.addEventListener("visibilitychange", () => {
  const button = document.getElementById(BUTTON_ID) as HTMLButtonElement | null;
  if (!button) return;
  if (document.hidden) stopArtisanLoop();
  else scheduleArtisanMove(button);
});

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
