/*
 * Runs on youtube.com pages. Injects a compact Shadow DOM Brief4you card at the top of the right-hand
 * sidebar (above recommended video thumbnails) on /watch pages, and answers the side panel (current time,
 * jump to a chapter). YouTube navigates without reloading, so it reacts to "yt-navigate-finish" and
 * observes DOM mutations. Never mounts more than one card.
 */
import type { Chapters, Link } from "../../src/types";
import type { AddReply, ExtMessage, TimeReply } from "./session";

const HOST_ID = "brief4you-watch-card";
const LEGACY_BUTTON_ID = "brief4you-add-button";
const text = (name: string) => chrome.i18n.getMessage(name) || name;

type CardStatus = "loading" | "signed-out" | "signing-in" | "idle" | "working" | "ready" | "error";
type ArtisanWork = "digging" | "distilling" | "writing";

interface CardState {
  status: CardStatus;
  videoId: string | null;
  link: Link | null;
  chapters: Chapters | null;
  webUrl: string | null;
  expanded: boolean;
  autoExpandOnFinish: boolean;
  error: string | null;
  stepIndex: number;
}

const STEPS: { work: ArtisanWork; labelKey: string; durationMs: number }[] = [
  { work: "digging", labelKey: "cardStep1", durationMs: 3200 },
  { work: "distilling", labelKey: "cardStep2", durationMs: 4200 },
  { work: "writing", labelKey: "cardStep3", durationMs: 6000 },
];

const state: CardState = {
  status: "loading",
  videoId: null,
  link: null,
  chapters: null,
  webUrl: null,
  expanded: false,
  autoExpandOnFinish: false,
  error: null,
  stepIndex: 0,
};

function formatTime(totalSeconds: number): string {
  const sec = Math.max(0, Math.floor(totalSeconds));
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = sec % 60;
  if (h > 0) return `${h}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
  return `${m}:${String(s).padStart(2, "0")}`;
}

let stepTimer: number | null = null;
let shadowRoot: ShadowRoot | null = null;
let hostEl: HTMLDivElement | null = null;
let themeObserver: MutationObserver | null = null;

function currentVideoId(): string | null {
  const url = new URL(location.href);
  if (url.pathname === "/watch") return url.searchParams.get("v");
  const match = url.pathname.match(/^\/(shorts|live)\/([^/?#]+)/);
  return match ? match[2] : null;
}

function video(): HTMLVideoElement | null {
  return document.querySelector<HTMLVideoElement>("video.html5-main-video") ?? document.querySelector("video");
}

function isDark(): boolean {
  return document.documentElement.hasAttribute("dark");
}

function clearStepTimer() {
  if (stepTimer !== null) {
    window.clearTimeout(stepTimer);
    stepTimer = null;
  }
}

function startStepTimer() {
  clearStepTimer();
  state.stepIndex = 0;
  const advance = () => {
    if (state.status !== "working") return;
    if (state.stepIndex >= STEPS.length - 1) return;
    stepTimer = window.setTimeout(() => {
      if (state.status !== "working") return;
      state.stepIndex = Math.min(state.stepIndex + 1, STEPS.length - 1);
      render();
      advance();
    }, STEPS[state.stepIndex].durationMs);
  };
  advance();
}

function stopWorking() {
  clearStepTimer();
  state.stepIndex = 0;
}

function syncTheme() {
  if (!hostEl) return;
  if (isDark()) hostEl.setAttribute("data-theme", "dark");
  else hostEl.setAttribute("data-theme", "light");
}

function createArtisanSvg(work: ArtisanWork): HTMLElement {
  const wrap = document.createElement("span");
  wrap.className = `violet-artisan artisan-${work}`;
  wrap.setAttribute("aria-hidden", "true");

  let prop = "";
  if (work === "digging") {
    prop = `
      <g class="artisan-prop-dig">
        <path d="M38 52c1.5-5.5 11.5-6.5 16 0Z" class="artisan-lavender" />
        <path d="M40 52c1.2-3.5 9-4 12.5 0" class="artisan-bright-stroke" stroke-width="1.6" stroke-linecap="round" />
        <g class="artisan-tool-swing">
          <line x1="33" y1="38" x2="48" y2="29" class="artisan-ink-stroke" stroke-width="2.6" stroke-linecap="round" />
          <path d="M44 24c4.5 1.8 7.5 5 8.5 9.2" class="artisan-bright-stroke" stroke-width="3.2" stroke-linecap="round" />
        </g>
        <circle cx="44" cy="42" r="1.9" class="artisan-speck artisan-speck-1" />
        <circle cx="49" cy="40" r="1.5" class="artisan-speck artisan-speck-2" />
        <circle cx="46" cy="45" r="1.2" class="artisan-speck artisan-speck-3" />
      </g>`;
  } else if (work === "distilling") {
    prop = `
      <g class="artisan-prop-distill">
        <path d="M44 33v7l-6.2 10.6a2.2 2.2 0 0 0 1.9 3.4h12.6a2.2 2.2 0 0 0 1.9-3.4L48 40v-7" class="artisan-glass" />
        <path d="M41.2 46l-2.6 4.6a1.4 1.4 0 0 0 1.2 2.1h12.4a1.4 1.4 0 0 0 1.2-2.1L50.8 46Z" class="artisan-bright" />
        <line x1="42.5" y1="33" x2="49.5" y2="33" class="artisan-ink-stroke" stroke-width="2.2" stroke-linecap="round" />
        <path d="M34 39l7 1.5" class="artisan-primary-stroke" stroke-width="3.4" stroke-linecap="round" />
        <circle cx="45.5" cy="29" r="2.2" class="artisan-bubble artisan-bubble-1" />
        <circle cx="49.5" cy="25" r="1.7" class="artisan-bubble artisan-bubble-2" />
        <circle cx="46.5" cy="20" r="1.3" class="artisan-bubble artisan-bubble-3" />
      </g>`;
  } else {
    prop = `
      <g class="artisan-prop-write">
        <rect x="39" y="34" width="16" height="17" rx="2.5" class="artisan-lavender" />
        <line x1="42" y1="39" x2="51.5" y2="39" class="artisan-bright-stroke" stroke-width="1.5" stroke-linecap="round" />
        <line x1="42" y1="43.5" x2="49" y2="43.5" class="artisan-bright-stroke" stroke-width="1.5" stroke-linecap="round" />
        <g class="artisan-tool-write">
          <path d="M41 36l8-10c2-2.5 5-2 5 0s-3.5 5-8 8l-5 2Z" class="artisan-bright" />
        </g>
        <circle cx="49" cy="21" r="1.3" class="artisan-bubble artisan-bubble-1" />
      </g>`;
  }

  wrap.innerHTML = `<svg viewBox="0 0 64 64" width="44" height="44" fill="none">
    <circle cx="32" cy="36" r="22" class="artisan-halo" />
    <ellipse cx="32" cy="54" rx="16" ry="3.5" class="artisan-shadow" />
    <g class="artisan-body">
      <rect x="20" y="34" width="16" height="16" rx="7" class="artisan-primary" />
      <ellipse cx="24" cy="51.5" rx="3.5" ry="2.2" class="artisan-ink" />
      <ellipse cx="32" cy="51.5" rx="3.5" ry="2.2" class="artisan-ink" />
      <circle cx="28" cy="24" r="9.5" class="artisan-primary" />
      <path d="M22 20c2.2-2.6 8.2-3 11.2-0.6" class="artisan-highlight-stroke" stroke-width="2.2" stroke-linecap="round" />
      <circle cx="26.5" cy="24.5" r="1.4" fill="#FFFFFF" />
      <circle cx="31.5" cy="24.5" r="1.4" fill="#FFFFFF" />
      <path d="M26.5 28.2c1.4 1.3 3.6 1.3 5 0" stroke="#FFFFFF" stroke-width="1.4" stroke-linecap="round" />
    </g>
    ${prop}
  </svg>`;
  return wrap;
}

/** Appends inline text with safe **bold** and *italic* formatting (no innerHTML). */
function appendInlineMarkdown(parent: HTMLElement, textValue: string) {
  const regex = /(\*\*[^*]+\*\*|\*[^*]+\*)/g;
  let lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = regex.exec(textValue)) !== null) {
    if (match.index > lastIndex) {
      parent.append(document.createTextNode(textValue.slice(lastIndex, match.index)));
    }
    const token = match[0];
    if (token.startsWith("**") && token.endsWith("**")) {
      const strong = document.createElement("strong");
      strong.textContent = token.slice(2, -2);
      parent.append(strong);
    } else if (token.startsWith("*") && token.endsWith("*")) {
      const em = document.createElement("em");
      em.textContent = token.slice(1, -1);
      parent.append(em);
    }
    lastIndex = match.index + token.length;
  }
  if (lastIndex < textValue.length) {
    parent.append(document.createTextNode(textValue.slice(lastIndex)));
  }
}

/** Minimal safe Markdown → DOM renderer for brief sections. */
function renderMarkdown(container: HTMLElement, markdown: string) {
  const lines = markdown.replace(/\r\n/g, "\n").split("\n");
  let list: HTMLUListElement | null = null;
  const closeList = () => {
    list = null;
  };

  for (const raw of lines) {
    const line = raw.trim();
    if (!line) {
      closeList();
      continue;
    }
    const headingMatch = line.match(/^#{1,4}\s+(.+)/);
    if (headingMatch) {
      closeList();
      const h = document.createElement("div");
      h.className = "md-heading";
      appendInlineMarkdown(h, headingMatch[1]);
      container.append(h);
      continue;
    }
    const bulletMatch = line.match(/^[-*•]\s+(.+)/);
    if (bulletMatch) {
      if (!list) {
        list = document.createElement("ul");
        list.className = "md-list";
        container.append(list);
      }
      const li = document.createElement("li");
      appendInlineMarkdown(li, bulletMatch[1]);
      list.append(li);
      continue;
    }
    closeList();
    const p = document.createElement("p");
    p.className = "md-p";
    appendInlineMarkdown(p, line);
    container.append(p);
  }
}

function makeChevron(expanded: boolean): SVGSVGElement {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("width", "16");
  svg.setAttribute("height", "16");
  svg.setAttribute("fill", "none");
  svg.setAttribute("aria-hidden", "true");
  svg.classList.add("chevron");
  if (expanded) svg.classList.add("open");
  const path = document.createElementNS(ns, "path");
  path.setAttribute("d", "M4 6l4 4 4-4");
  path.setAttribute("stroke", "currentColor");
  path.setAttribute("stroke-width", "1.8");
  path.setAttribute("stroke-linecap", "round");
  path.setAttribute("stroke-linejoin", "round");
  svg.append(path);
  return svg;
}

const CARD_STYLE = `
:host {
  display: block;
  margin-bottom: 12px;
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif;
  --b4y-bg: #ffffff;
  --b4y-bg-subtle: #f8f7fb;
  --b4y-border: #e5e2ee;
  --b4y-text: #16141f;
  --b4y-muted: #5d586e;
  --b4y-accent: #5722b8;
  --b4y-accent-hover: #471b99;
  --b4y-accent-ink: #3b1385;
  --b4y-violet-soft: #f3eeff;
  --b4y-violet-border: #ddd6fe;
  --b4y-danger-bg: #ffebe9;
  --b4y-danger-text: #b42318;
  --b4y-success-bg: #ecfdf3;
  --b4y-success-text: #067647;
}
:host([data-theme="dark"]) {
  --b4y-bg: #18181b;
  --b4y-bg-subtle: #202026;
  --b4y-border: #32323c;
  --b4y-text: #f3f2f7;
  --b4y-muted: #a6a1b5;
  --b4y-accent: #7c4dff;
  --b4y-accent-hover: #9068ff;
  --b4y-accent-ink: #d8c8ff;
  --b4y-violet-soft: #2a2140;
  --b4y-violet-border: #443568;
  --b4y-danger-bg: #3b1818;
  --b4y-danger-text: #fca5a5;
  --b4y-success-bg: #122e22;
  --b4y-success-text: #6ee7b7;
}

.card {
  background: var(--b4y-bg);
  color: var(--b4y-text);
  border: 1px solid var(--b4y-border);
  border-radius: 12px;
  overflow: hidden;
  transition: border-color 180ms ease, box-shadow 180ms ease;
}
.card.ready.expanded {
  border-color: var(--b4y-violet-border);
}

.header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 12px;
  min-height: 44px;
  box-sizing: border-box;
}
.header.clickable {
  cursor: pointer;
}
.header.clickable:hover {
  background: var(--b4y-bg-subtle);
}

.brand {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.brand img {
  width: 22px;
  height: 22px;
  flex-shrink: 0;
}
.brand-title {
  font-size: 13px;
  font-weight: 600;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.status-pill {
  font-size: 11px;
  font-weight: 600;
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--b4y-success-bg);
  color: var(--b4y-success-text);
  white-space: nowrap;
  flex-shrink: 0;
}

.actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}

.btn {
  appearance: none;
  border: 0;
  border-radius: 999px;
  padding: 6px 12px;
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
  line-height: 1.2;
  transition: background 150ms ease, opacity 150ms ease, transform 80ms ease;
}
.btn:active { transform: scale(0.98); }
.btn:disabled { opacity: 0.65; cursor: progress; }
.btn-primary {
  background: var(--b4y-accent);
  color: #ffffff;
}
.btn-primary:hover:not(:disabled) {
  background: var(--b4y-accent-hover);
}
.btn-ghost {
  background: transparent;
  color: var(--b4y-muted);
  padding: 5px 8px;
}
.btn-ghost:hover {
  background: var(--b4y-violet-soft);
  color: var(--b4y-text);
}

.icon-btn {
  appearance: none;
  border: 0;
  background: transparent;
  color: var(--b4y-muted);
  width: 28px;
  height: 28px;
  border-radius: 999px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}
.icon-btn:hover {
  background: var(--b4y-violet-soft);
  color: var(--b4y-text);
}
.chevron {
  transition: transform 200ms cubic-bezier(0.22, 1, 0.36, 1);
}
.chevron.open {
  transform: rotate(180deg);
}

.hint-row {
  padding: 0 12px 10px;
  font-size: 12px;
  color: var(--b4y-muted);
  line-height: 1.4;
}

.error-row {
  margin: 0 12px 10px;
  padding: 8px 10px;
  border-radius: 8px;
  background: var(--b4y-danger-bg);
  color: var(--b4y-danger-text);
  font-size: 12px;
  line-height: 1.4;
}

/* Artisan working state */
.working {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px 12px 12px;
  background: var(--b4y-bg-subtle);
  border-top: 1px solid var(--b4y-border);
}
.working-copy {
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-width: 0;
}
.working-label {
  font-size: 13px;
  font-weight: 500;
  color: var(--b4y-text);
  animation: b4y-fade-up 240ms cubic-bezier(0.22, 1, 0.36, 1);
}
.dots {
  display: flex;
  gap: 5px;
}
.dot {
  width: 6px;
  height: 6px;
  border-radius: 999px;
  background: var(--b4y-violet-border);
  transition: background 200ms ease, width 200ms ease;
}
.dot.done { background: var(--b4y-accent); opacity: 0.5; }
.dot.active { background: var(--b4y-accent); width: 16px; }

@keyframes b4y-fade-up {
  from { opacity: 0; transform: translateY(3px); }
  to { opacity: 1; transform: translateY(0); }
}

/* Expandable brief body */
.body-wrap {
  display: grid;
  grid-template-rows: 0fr;
  transition: grid-template-rows 260ms cubic-bezier(0.22, 1, 0.36, 1);
}
.body-wrap.open {
  grid-template-rows: 1fr;
}
.body-inner {
  overflow: hidden;
}
.brief-content {
  border-top: 1px solid var(--b4y-border);
  padding: 12px;
  max-height: 440px;
  overflow-y: auto;
  font-size: 13px;
  line-height: 1.52;
}
.section {
  margin-bottom: 12px;
}
.section:last-child {
  margin-bottom: 0;
}
.section-title {
  font-size: 11px;
  font-weight: 700;
  text-transform: uppercase;
  letter-spacing: 0.04em;
  color: var(--b4y-accent-ink);
  margin: 0 0 6px;
}
.md-heading {
  font-weight: 600;
  margin: 8px 0 4px;
}
.md-p {
  margin: 0 0 6px;
}
.md-p:last-child {
  margin-bottom: 0;
}
.md-list {
  margin: 0 0 6px;
  padding-left: 18px;
}
.md-list li {
  margin-bottom: 4px;
}
.empty-note {
  font-size: 12px;
  color: var(--b4y-muted);
  margin: 0;
}
.status-pill.error {
  background: var(--b4y-danger-bg);
  color: var(--b4y-danger-text);
}
.status-pill.neutral {
  background: var(--b4y-violet-soft);
  color: var(--b4y-accent-ink);
}
.inline-error {
  padding: 8px 10px;
  border-radius: 8px;
  background: var(--b4y-danger-bg);
  color: var(--b4y-danger-text);
  font-size: 12px;
  line-height: 1.4;
}
.inline-error-actions {
  margin-top: 8px;
}
.chapters-list {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.chapter-row {
  appearance: none;
  border: 0;
  background: transparent;
  color: var(--b4y-text);
  display: flex;
  align-items: flex-start;
  gap: 8px;
  width: 100%;
  text-align: left;
  padding: 5px 6px;
  border-radius: 7px;
  font-size: 12px;
  line-height: 1.35;
  cursor: pointer;
}
.chapter-row:hover {
  background: var(--b4y-violet-soft);
}
.chapter-time {
  font-variant-numeric: tabular-nums;
  font-weight: 600;
  color: var(--b4y-accent);
  flex-shrink: 0;
  min-width: 36px;
}

.footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-top: 1px solid var(--b4y-border);
  background: var(--b4y-bg-subtle);
}
.footer-link {
  font-size: 12px;
  font-weight: 600;
  color: var(--b4y-accent);
  text-decoration: none;
}
.footer-link:hover {
  text-decoration: underline;
}

/* Violet Artisan */
.violet-artisan {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}
.artisan-halo { fill: var(--b4y-violet-soft); }
.artisan-shadow { fill: var(--b4y-accent); opacity: 0.16; }
.artisan-primary { fill: var(--b4y-accent); }
.artisan-primary-stroke { stroke: var(--b4y-accent); }
.artisan-bright { fill: #7c4dff; }
.artisan-bright-stroke { stroke: #7c4dff; }
.artisan-ink { fill: var(--b4y-accent-ink); }
.artisan-ink-stroke { stroke: var(--b4y-accent-ink); }
.artisan-lavender { fill: var(--b4y-violet-border); }
.artisan-glass { fill: rgba(255, 255, 255, 0.88); stroke: var(--b4y-accent-ink); stroke-width: 1.8; stroke-linejoin: round; }
.artisan-highlight-stroke { stroke: rgba(255, 255, 255, 0.45); }
.artisan-speck { fill: #7c4dff; }
.artisan-bubble { fill: #7c4dff; opacity: 0; }

.artisan-body { transform-origin: 28px 50px; animation: artisan-bob 1.2s ease-in-out infinite; }
@keyframes artisan-bob {
  0%, 100% { transform: translateY(0) scaleY(1); }
  50% { transform: translateY(-2px) scaleY(1.03); }
}
.artisan-tool-swing { transform-origin: 33px 38px; animation: artisan-swing 0.95s ease-in-out infinite; }
@keyframes artisan-swing {
  0%, 100% { transform: rotate(-28deg); }
  45% { transform: rotate(22deg); }
  55% { transform: rotate(18deg); }
}
.artisan-speck-1 { animation: artisan-speck-pop 0.95s ease-out infinite 0.38s; }
.artisan-speck-2 { animation: artisan-speck-pop 0.95s ease-out infinite 0.44s; }
.artisan-speck-3 { animation: artisan-speck-pop 0.95s ease-out infinite 0.50s; }
@keyframes artisan-speck-pop {
  0% { opacity: 0; transform: translate(0, 0) scale(0.4); }
  25% { opacity: 1; transform: translate(2px, -7px) scale(1); }
  100% { opacity: 0; transform: translate(6px, -12px) scale(0.2); }
}
.artisan-distilling .artisan-body { animation-duration: 1.8s; }
.artisan-bubble-1 { animation: artisan-bubble-rise 1.6s ease-out infinite; }
.artisan-bubble-2 { animation: artisan-bubble-rise 1.6s ease-out infinite 0.45s; }
.artisan-bubble-3 { animation: artisan-bubble-rise 1.6s ease-out infinite 0.9s; }
@keyframes artisan-bubble-rise {
  0% { opacity: 0; transform: translateY(4px) scale(0.5); }
  30% { opacity: 0.95; transform: translateY(-2px) scale(1); }
  100% { opacity: 0; transform: translateY(-12px) scale(0.3); }
}
.artisan-tool-write { transform-origin: 41px 36px; animation: artisan-write 0.9s ease-in-out infinite; }
@keyframes artisan-write {
  0%, 100% { transform: translate(-2px, 0) rotate(-6deg); }
  50% { transform: translate(3px, 1.5px) rotate(8deg); }
}

@media (prefers-reduced-motion: reduce) {
  .artisan-body, .artisan-tool-swing, .artisan-speck, .artisan-bubble, .artisan-tool-write, .working-label {
    animation: none !important;
  }
  .body-wrap, .chevron, .btn, .dot {
    transition: none !important;
  }
}
`;

function handleMakeBrief() {
  if (state.status === "working") return;
  state.status = "working";
  state.error = null;
  state.autoExpandOnFinish = true;
  state.expanded = false;
  startStepTimer();
  render();

  const requestVideoId = state.videoId;
  const message: ExtMessage = { type: "brief4you:add", url: location.href, openPanel: false };
  chrome.runtime.sendMessage(message, (reply?: AddReply) => {
    if (state.videoId !== requestVideoId) return; // user navigated away
    stopWorking();
    if (chrome.runtime.lastError || !reply) {
      state.status = "error";
      state.error = text("buttonError");
      render();
      return;
    }
    if (reply.signedOut) {
      state.status = "signed-out";
      state.error = null;
      render();
      return;
    }
    if (!reply.ok) {
      state.status = "error";
      state.error = reply.error || text("buttonError");
      render();
      return;
    }
    state.status = "ready";
    state.link = reply.link ?? state.link;
    state.chapters = reply.chapters ?? state.chapters;
    state.webUrl = reply.webUrl ?? state.webUrl;
    state.expanded = state.autoExpandOnFinish;
    state.autoExpandOnFinish = false;
    render();
  });
}

function handleReanalyze() {
  const linkId = state.link?.id;
  if (!linkId || state.status === "working") return;
  state.status = "working";
  state.error = null;
  state.autoExpandOnFinish = true;
  state.expanded = false;
  startStepTimer();
  render();

  const requestVideoId = state.videoId;
  const message: ExtMessage = { type: "brief4you:reanalyze", linkId, url: location.href };
  chrome.runtime.sendMessage(message, (reply?: AddReply) => {
    if (state.videoId !== requestVideoId) return;
    stopWorking();
    if (chrome.runtime.lastError || !reply) {
      state.status = "ready";
      state.expanded = true;
      state.autoExpandOnFinish = false;
      render();
      return;
    }
    if (reply.signedOut) {
      state.status = "signed-out";
      state.error = null;
      render();
      return;
    }
    state.status = "ready";
    if (reply.link) state.link = reply.link;
    if (reply.chapters !== undefined) state.chapters = reply.chapters;
    if (reply.webUrl) state.webUrl = reply.webUrl;
    state.expanded = true;
    state.autoExpandOnFinish = false;
    render();
  });
}

function handleSignIn() {
  if (state.status === "signing-in") return;
  state.status = "signing-in";
  state.error = null;
  render();

  chrome.runtime.sendMessage({ type: "brief4you:sign-in" } satisfies ExtMessage, (reply?: AddReply) => {
    if (chrome.runtime.lastError || !reply?.ok) {
      state.status = "signed-out";
      state.error = reply?.error || text("cardAuthError");
      render();
      return;
    }
    runLookup(state.videoId);
  });
}

function handleOpenPanel() {
  chrome.runtime.sendMessage({ type: "brief4you:open-panel" } satisfies ExtMessage, () => {
    void chrome.runtime.lastError;
  });
}

function runLookup(videoId: string | null) {
  if (!videoId) return;
  state.status = "loading";
  state.error = null;
  render();

  chrome.runtime.sendMessage({ type: "brief4you:lookup", url: location.href } satisfies ExtMessage, (reply?: AddReply) => {
    if (state.videoId !== videoId) return;
    if (chrome.runtime.lastError || !reply) {
      state.status = "idle";
      render();
      return;
    }
    if (reply.signedOut) {
      state.status = "signed-out";
      state.link = null;
      state.chapters = null;
      state.webUrl = null;
      state.expanded = false;
      render();
      return;
    }
    if (reply.saved) {
      state.status = "ready";
      state.link = reply.link ?? null;
      state.chapters = reply.chapters ?? null;
      state.webUrl = reply.webUrl ?? null;
      state.expanded = false; // keep collapsed on repeat visits until user expands
    } else {
      state.status = "idle";
      state.link = null;
      state.chapters = null;
      state.webUrl = null;
      state.expanded = false;
    }
    render();
  });
}

function render() {
  if (!shadowRoot) return;
  syncTheme();

  // Keep the style tag intact and replace only the card node.
  const existingCard = shadowRoot.querySelector(".card");
  existingCard?.remove();

  const card = document.createElement("div");
  card.className = `card ${state.status}${state.expanded ? " expanded" : ""}`;

  // Header
  const header = document.createElement("div");
  header.className = state.status === "ready" ? "header clickable" : "header";

  const brand = document.createElement("div");
  brand.className = "brand";
  const icon = document.createElement("img");
  icon.src = chrome.runtime.getURL("icons/icon32.png");
  icon.alt = "";
  const title = document.createElement("span");
  title.className = "brand-title";
  title.textContent = "Brief4you";
  brand.append(icon, title);

  if (state.status === "ready") {
    const pill = document.createElement("span");
    const analysisStatus = state.link?.analysis_status;
    if (analysisStatus === "error") {
      pill.className = "status-pill error";
      pill.textContent = text("cardStatusError");
    } else if (analysisStatus === "done") {
      pill.className = "status-pill";
      pill.textContent = text("cardReady");
    } else {
      pill.className = "status-pill neutral";
      pill.textContent = text("cardSaved");
    }
    brand.append(pill);
  }

  const actions = document.createElement("div");
  actions.className = "actions";

  if (state.status === "signed-out" || state.status === "signing-in") {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "btn btn-primary";
    btn.disabled = state.status === "signing-in";
    btn.textContent = state.status === "signing-in" ? text("cardConnecting") : text("cardConnect");
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      handleSignIn();
    });
    actions.append(btn);
  } else if (state.status === "idle" || state.status === "loading") {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "btn btn-primary";
    btn.disabled = state.status === "loading";
    btn.textContent = text("buttonAdd");
    btn.title = text("buttonTooltip");
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      handleMakeBrief();
    });
    actions.append(btn);
  } else if (state.status === "error") {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "btn btn-primary";
    btn.textContent = text("cardRetry");
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      handleMakeBrief();
    });
    actions.append(btn);
  } else if (state.status === "ready") {
    const toggle = document.createElement("button");
    toggle.type = "button";
    toggle.className = "icon-btn";
    toggle.setAttribute("aria-expanded", String(state.expanded));
    toggle.setAttribute("aria-label", state.expanded ? text("cardCollapse") : text("cardExpand"));
    toggle.append(makeChevron(state.expanded));
    actions.append(toggle);

    header.addEventListener("click", () => {
      state.expanded = !state.expanded;
      render();
    });
  }

  header.append(brand, actions);
  card.append(header);

  // State body
  if (state.status === "signed-out") {
    const hint = document.createElement("div");
    hint.className = "hint-row";
    hint.textContent = text("cardSignedOutHint");
    card.append(hint);
    if (state.error) {
      const err = document.createElement("div");
      err.className = "error-row";
      err.textContent = state.error;
      card.append(err);
    }
  } else if (state.status === "error" && state.error) {
    const err = document.createElement("div");
    err.className = "error-row";
    err.textContent = state.error;
    card.append(err);
  } else if (state.status === "working") {
    const step = STEPS[Math.min(state.stepIndex, STEPS.length - 1)];
    const working = document.createElement("div");
    working.className = "working";
    working.setAttribute("role", "status");
    working.setAttribute("aria-live", "polite");

    const artisan = createArtisanSvg(step.work);
    const copy = document.createElement("div");
    copy.className = "working-copy";
    const label = document.createElement("span");
    label.className = "working-label";
    label.textContent = text(step.labelKey);

    const dots = document.createElement("div");
    dots.className = "dots";
    dots.setAttribute("aria-hidden", "true");
    STEPS.forEach((_, i) => {
      const dot = document.createElement("span");
      dot.className = i < state.stepIndex ? "dot done" : i === state.stepIndex ? "dot active" : "dot";
      dots.append(dot);
    });

    copy.append(label, dots);
    working.append(artisan, copy);
    card.append(working);
  } else if (state.status === "ready") {
    const bodyWrap = document.createElement("div");
    bodyWrap.className = state.expanded ? "body-wrap open" : "body-wrap";
    const bodyInner = document.createElement("div");
    bodyInner.className = "body-inner";

    const content = document.createElement("div");
    content.className = "brief-content";
    const sections = state.link?.analysis?.sections ?? [];
    const analysisStatus = state.link?.analysis_status;

    if (sections.length > 0) {
      for (const sec of sections) {
        const block = document.createElement("div");
        block.className = "section";
        const heading = document.createElement("div");
        heading.className = "section-title";
        heading.textContent = sec.title;
        block.append(heading);
        renderMarkdown(block, sec.content);
        content.append(block);
      }
    } else if (analysisStatus === "error") {
      const block = document.createElement("div");
      block.className = "section";
      const heading = document.createElement("div");
      heading.className = "section-title";
      heading.textContent = text("cardSummaryTitle");
      block.append(heading);

      const errBox = document.createElement("div");
      errBox.className = "inline-error";
      const errMsg = document.createElement("div");
      errMsg.textContent = state.link?.analysis_error || text("cardAnalysisError");
      errBox.append(errMsg);

      if (state.link?.id) {
        const errActions = document.createElement("div");
        errActions.className = "inline-error-actions";
        const retryBtn = document.createElement("button");
        retryBtn.type = "button";
        retryBtn.className = "btn btn-primary";
        retryBtn.textContent = text("cardReanalyze");
        retryBtn.addEventListener("click", (e) => {
          e.stopPropagation();
          handleReanalyze();
        });
        errActions.append(retryBtn);
        errBox.append(errActions);
      }
      block.append(errBox);
      content.append(block);
    } else {
      const note = document.createElement("p");
      note.className = "empty-note";
      note.textContent = text("cardNoBrief");
      content.append(note);
    }

    const chapterItems = state.chapters?.chapters ?? [];
    if (chapterItems.length > 0) {
      const block = document.createElement("div");
      block.className = "section";
      const heading = document.createElement("div");
      heading.className = "section-title";
      heading.textContent = text("cardChaptersTitle");
      block.append(heading);

      const list = document.createElement("div");
      list.className = "chapters-list";
      for (const ch of chapterItems) {
        const row = document.createElement("button");
        row.type = "button";
        row.className = "chapter-row";
        row.addEventListener("click", () => {
          const player = video();
          if (player) {
            player.currentTime = Math.max(0, ch.start_seconds);
            void player.play().catch(() => undefined);
          }
        });
        const stamp = document.createElement("span");
        stamp.className = "chapter-time";
        stamp.textContent = formatTime(ch.start_seconds);
        const label = document.createElement("span");
        label.textContent = ch.title;
        row.append(stamp, label);
        list.append(row);
      }
      block.append(list);
      content.append(block);
    }

    const footer = document.createElement("div");
    footer.className = "footer";
    if (state.webUrl) {
      const a = document.createElement("a");
      a.className = "footer-link";
      a.href = state.webUrl;
      a.target = "_blank";
      a.rel = "noopener noreferrer";
      a.textContent = text("cardOpenWeb");
      footer.append(a);
    }
    const panelBtn = document.createElement("button");
    panelBtn.type = "button";
    panelBtn.className = "btn btn-ghost";
    panelBtn.textContent = text("cardOpenPanel");
    panelBtn.addEventListener("click", handleOpenPanel);
    footer.append(panelBtn);

    bodyInner.append(content, footer);
    bodyWrap.append(bodyInner);
    card.append(bodyWrap);
  }

  shadowRoot.append(card);
}

function ensureCard() {
  // Remove legacy under-title button so there's only one YouTube entry point.
  document.getElementById(LEGACY_BUTTON_ID)?.remove();

  const videoId = currentVideoId();
  if (!videoId || !location.pathname.startsWith("/watch")) {
    stopWorking();
    hostEl?.remove();
    hostEl = null;
    shadowRoot = null;
    state.videoId = null;
    return;
  }

  const anchor =
    document.querySelector("#secondary-inner") ??
    document.querySelector("ytd-watch-flexy #secondary");
  if (!anchor) return; // layout not drawn yet; observer will retry

  if (!hostEl || !document.getElementById(HOST_ID)) {
    hostEl = document.createElement("div");
    hostEl.id = HOST_ID;
    shadowRoot = hostEl.attachShadow({ mode: "open" });
    const style = document.createElement("style");
    style.textContent = CARD_STYLE;
    shadowRoot.append(style);
    syncTheme();
    if (!themeObserver) {
      themeObserver = new MutationObserver(syncTheme);
      themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["dark"] });
    }
  }

  if (hostEl.parentElement !== anchor || anchor.firstElementChild !== hostEl) {
    anchor.prepend(hostEl);
  }

  if (state.videoId !== videoId) {
    stopWorking();
    state.videoId = videoId;
    state.link = null;
    state.chapters = null;
    state.webUrl = null;
    state.expanded = false;
    state.autoExpandOnFinish = false;
    state.error = null;
    runLookup(videoId);
  }
}

let scheduled = false;
const schedule = () => {
  if (scheduled) return;
  scheduled = true;
  requestAnimationFrame(() => {
    scheduled = false;
    ensureCard();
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
  if (message.type === "brief4you:auth-changed") {
    if (state.videoId) runLookup(state.videoId);
    return false;
  }
  if (message.type === "brief4you:saved") {
    const id = currentVideoId();
    if (id && message.link?.video_id === id) {
      stopWorking();
      state.status = "ready";
      state.link = message.link;
      if (message.chapters !== undefined) state.chapters = message.chapters;
      state.webUrl = message.webUrl ?? state.webUrl;
      if (state.autoExpandOnFinish) {
        state.expanded = true;
        state.autoExpandOnFinish = false;
      }
      render();
    }
    return false;
  }
  return false;
});
