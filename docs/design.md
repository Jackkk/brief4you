# Brief4you — Design System (`design.md`)

**Single source of truth** for visual identity, interaction patterns, components, and UI rules across **Web**, **Chrome Extension**, and **iPhone App**.  
**Exact values:** [`design-tokens.json`](./design-tokens.json) (never duplicate hex codes in prose).  
**Pending store tasks:** [`release-checklist.md`](./release-checklist.md).

---

## 1. Brand Identity — *The Brief Ribbon*

- **Logo:** Active mark is **Logo B** (continuous monoline cyan→blue→violet `B` with centered play triangle; PNG assets in `frontend/public/logo-b.png`, `favicon.png`, extension icons, and iOS `BrandMark` / `AppIcon-1024`). Keep 25% clear space; never distort or place on busy photos. *(Original Logo A remains at `frontend/public/logo.svg` for archive.)*
- **Wordmark:** **`Brief`** (primary ink) **`4`** (brand blue) **`you`** (brand violet).
- **Mode Grammar (Color as Meaning):**
  - **Blue ribbon** (`brand.cyan → brand.blue`) = **Watch, Read & Capture** (*Library, Projects, YouTube, PDFs, Web*).
  - **Dark-violet audio cards** (`gradient.audioDarkCard`) = **Listen & Podcasts** (*Episodes, Mini-player, Private Podcast Feed*) with crisp white titles, `#DDD6FE` metadata, **white play/pause buttons**, and luminous white→lavender capsule waveforms.
- **85 / 15 Daylight Rule:** ~85% of reading/library screens stay airy canvas/surface (`theme.light` or `theme.dark`). Reserve blue and dark-violet fills strictly for mode accents, active states, and audio cards.
- **Signature Details:** Tabular mono timecodes (`06:14`, `4m read`) and tactile rounded capsule buttons.

---

## 2. Navigation & Copy Rules

- **Primary navigation:** **`Library · Feeds · Projects · Podcasts`** on Web & iOS; compact footer links (`Library · Feeds · Podcasts`) in Chrome.
- **Header hygiene:** No duplicate `Admin` tab in Web top nav (keep inside avatar menu). No plan badge (`Free`/`Admin`/`Owner`) in top bar (keep in Profile). Use a dedicated **Notifications Bell** for Inbox/Messages.
- **Neutral wording:** Always say **`Private Podcast Feed`** — *"Listen in your favorite podcast app."* Never use proprietary app/platform names (`CarPlay`, etc.) in headings.
- **Plain-language copy (no cryptic abbreviations):**

| Don't Use | Use Instead |
|---|---|
| `Links` / `From my RSS` / `Podcast` | `Library` / `Feeds` / `Podcasts` |
| `✓ Q · 02` or `✓ Queued · 02` | `+ Add to podcast` → `✓ In podcast` (card) · `In podcast (2)` (filter chip) |
| `Private Podcast RSS Feed (Apple Podcasts / CarPlay)` | `Private Podcast Feed` — *"Listen in your favorite podcast app."* |
| `AI Analysis Complete!` | `Brief ready` |
| `confirm("Delete?")` / `alert(...)` | In-app `ConfirmDialog` / `Toast` |

---

## 3. Reusable Component Specs

### Buttons & Controls
- Full pill shape (`radius.pill` / SwiftUI `Capsule()`). Variants: **Primary (Read blue)**, **Audio Primary (dark violet / white on dark card)**, **Secondary (subtle surface)**, **Ghost Icon**, **Destructive (danger red)**.
- Press feedback: `scale(0.97)` on Web/Chrome; native spring/haptics on iOS. Minimum touch target: `44×44pt` (iOS), `36×36px` (Web/Chrome).

### Mandatory Instant Tooltips *(Web & Chrome)*
- **Every button, icon button, and action pill** on Web and Chrome MUST provide an instant accessible tooltip (`[data-tip]` CSS token, `150ms` hover/focus delay, `aria-describedby`, `bgTooltip` / `textTooltip`). Never rely solely on native HTML `title`.

### Core Cards
- **`BriefCard`:** `radius.card`, `1px solid borderDefault`, top blue ribbon accent. Shows: mono `TimecodeChip` + source tag → title (max 2 lines) → status line → **max 2 primary actions** (`Read brief` + `+ Add to podcast` / `✓ In podcast`) + `⋯` overflow menu (*Projects, Copy link/MD, Download PDF, Edit, Delete*).
- **`AudioPlayerCard`:** `gradient.audioDarkCard`, `#6D28D9` border, `shadow.audioCard`. White circular play/pause button, white→lavender played waveform capsules, translucent unplayed bars, frosted ghost pills (`Download`, `Open player`).
- **`PrivatePodcastFeedCard`:** Dark-violet soft gradient (`#240A60 → #351182`), masked recessed URL box, crisp white `Copy URL` pill, secondary `Rotate` / `Revoke` pills.

### Navigation, Dialogs & States
- **Podcast Sub-tabs:** **`Episodes · Create (n) · Schedule`** segmented pill bar on Web.
- **Dialogs & Toasts:** In-app `ConfirmDialog` (`role="alertdialog"`) replaces native `confirm()`; floating pill `Toast` offers explicit **`Play` / `Download`** (never surprise auto-download).
- **Loading & Cold Start:** Calm spinner + *"Waking up your library…"* on Render cold starts — never styled as a red error.
- **Empty & Error States:** Friendly action-oriented copy with an inline button (never redirect users to another tab just to add an item). Never expose raw debug dumps in UI.

---

## 4. Platform-Specific Guidelines

| Aspect | Web App (`frontend/src`) | Chrome Extension (`frontend/extension`) | iPhone App (`MyTestApp`) |
|---|---|---|---|
| **Layout** | Responsive desktop (`max-width: 1120px`), sticky header, pill nav | Narrow **320–420px** vertical side panel | Native bottom `TabView` (`Library · Feeds · Projects · Podcasts`) + docked `PlayerBar` |
| **Tokens** | `:root` CSS vars + `@media (prefers-color-scheme: dark)` in `styles.css` | Inherits `styles.css` tokens in `ext.css` | `Shared/Theme.swift` matching `design-tokens.json` |
| **Capture** | Unified `+ Add` modal (auto-detects type) | Context-smart 1-CTA card + collapsed `More options` | Share Extension (no debug dumps) + in-app add |
| **Icons** | Rounded-cap stroke SVG (`1.75–2px`) | Same SVG icon set | Valid **SF Symbols** (never AI sparkle icons) |

---

## 5. Rules for Future UI Development
1. **Never hardcode hex colors** — always reference `design-tokens.json` CSS vars / `Theme`.
2. **Respect Light & Dark Mode** and `prefers-reduced-motion` on every new component.
3. **Every Web & Chrome button gets an instant `[data-tip]` tooltip** and `aria-label` (for icon-only controls).
4. **Zero native browser dialogs** (`alert()`, `confirm()`, `prompt()`).
5. **Cross-platform consistency:** Keep **`Library · Feeds · Projects · Podcasts`**, **`Private Podcast Feed`**, and plain-language labels aligned across Web, Chrome, and iOS.
