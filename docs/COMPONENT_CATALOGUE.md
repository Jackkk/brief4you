# Brief4you — Component Catalogue (`COMPONENT_CATALOGUE.md`)

**Companion to:** [`DESIGN.md`](./DESIGN.md) and [`design-tokens.json`](./design-tokens.json)  
**Scope:** Reusable component specifications across **Web**, **Chrome Extension**, and **iPhone App** — no production code refactored yet.

---

## 1. Buttons, Controls & Instant Tooltips

### `Button` (Pill Shape — `radius.pill`)
| Variant | Fill (Light / Dark) | Text | Use For |
|---|---|---|---|
| **Primary (Read)** | `#005FFE` / `#005FFE` | `#FFFFFF` | `+ Add`, `Read brief`, `Save & brief this page` |
| **Audio Primary** | `gradient.audioDarkCard` / `#FFFFFF` on dark card | `#FFFFFF` / `#3B1294` | `Create episode`, `Copy feed URL`, `Play` |
| **Secondary** | `#F1F5F9` / `#1C2436` | `textPrimary` | `+ Add to podcast`, `Cancel`, `Download` |
| **Ghost / Icon** | Transparent (hover `bgSubtle`) | `textSecondary` | `⋯` menu, `Bell`, close `×`, toolbar icons |
| **Destructive** | `transparent` (hover `dangerBg`) | `#CF222E` | `Delete brief`, `Delete project`, `Sign out` |

**States:** Default · Hover (subtle lift/tint) · Active (`scale(0.97)`) · Focus-visible (`2px solid #005FFE`, `offset: 2px`) · Disabled (`opacity: 0.45`, `cursor: not-allowed`) · Loading (inline spinner replacing icon, preserves width).

### `Tooltip` *(Mandatory on ALL Web & Chrome Buttons — Decision D12)*
- **Trigger:** Hover or keyboard focus after **`150ms`** delay; dismisses instantly on blur/Esc/pointer leave.
- **Visual:** `bgTooltip` (`#0F172A` light / `#F8FAFC` dark), `textTooltip`, `radius.pill`, `padding: 6px 10px`, `font-size: 12px`, `shadow.popover`, `zIndex.tooltip`.
- **Accessibility:** `role="tooltip"` linked via `aria-describedby`. Never rely solely on native HTML `title` attribute.
- **Example tooltip copy:**
  - **`+ Add`:** *"Save a YouTube video, PDF, article, or feed"*
  - **`+ Add to podcast`:** *"Queue this brief to include in your next audio episode"*
  - **`✓ In podcast`:** *"Already in your podcast queue — click to remove"*
  - **`In podcast (2)` filter chip:** *"Show only the 2 briefs currently queued for your next podcast"*
  - **`⋯` menu:** *"More actions: projects, copy link, download, delete"*
  - **Bell:** *"Open your inbox and scheduled podcast alerts"*

### `TimecodeChip` *(Mono Effort Indicator)*
- **Visual:** `radius.pill`, `padding: 4px 10px`, `font-family: mono`, `11.5px`, `tabular-nums`.
- **Read mode:** `bg: #E6F0FF`, `text: #005FFE` (e.g., `▶ 06:14`, `4m read`).
- **Audio mode:** `bg: rgba(255,255,255,0.16)`, `text: #E9D5FF` (e.g., `04:12 / 12:00`).

---

## 2. Cards & Content Containers

### `BriefCard` *(Unified Card for YouTube, PDF, Article & Feed Post)*
- **Container:** `bgSurface`, `border: 1px solid borderDefault`, `radius.card (20px)`, `5px` top **`readRibbon`** edge bar.
- **Anatomy:**
  1. Meta row: `TimecodeChip` + uppercase source label (`YOUTUBE · RESEARCH`, `PDF · 38 PAGES`)
  2. Title: `titleMd` (`19px` Web / `15px` iOS), max 2 lines
  3. Status line: `bodySm` muted (*"Brief ready · 4 clickable chapters · Saved today"*)
  4. **Max 2 actions:** `Read brief` (Primary blue) + **`+ Add to podcast`** (toggles to **`✓ In podcast`**) + **`⋯`** overflow menu (`Add to project · Copy link/MD · Download PDF · Edit title · Delete`).
- **Platform adaptation:**
  - *Web:* Horizontal row layout in List, 2–3 col grid in Gallery (same actions in both!).
  - *Chrome:* Single stacked compact card for active tab.
  - *iOS:* Compact card with native **leading swipe** (*Add to podcast*) and **trailing swipe** (*Move / Delete*).

### `AudioPlayerCard` *(Dark-Violet Podcast Reader — Decision D9)*
- **Container:** `gradient.audioDarkCard`, `border: 1px solid #6D28D9`, `radius.card (20px)`, `shadow.audioCard`.
- **Foreground:** Pure white title (`#FFFFFF`), lavender metadata (`#DDD6FE`), **white circular play/pause button** (`48px` Web, `48pt` iOS) with `#3B1294` glyph.
- **Capsule Waveform:** Vertical rounded bars (`rx: 3px`); played = `white → #D8B4FE`, unplayed = `rgba(255,255,255,0.28)`. Interactive click/drag scrubbing.
- **Secondary controls:** Frosted ghost pill (`Download`, `Open player`) — `rgba(255,255,255,0.16)` bg, `rgba(255,255,255,0.32)` border, `#FFFFFF` text.

### `PrivatePodcastFeedCard` *(Neutral Wording — Decision D3)*
- **Container:** Dark-violet soft gradient (`#240A60 → #351182`), `#5B21B6` border, `radius.card`.
- **Copy:** Title **`Private Podcast Feed`**, subtitle *"Listen in your favorite podcast app."* (no `CarPlay` or third-party app names in headings).
- **Controls:** Masked URL box (`#120430` inset), crisp white **`Copy URL`** pill, and `⋯` menu (`Rotate URL`, `Disable feed`).

### `OverflowMenu` (`⋯`)
- Popover (`radius.popover`, `shadow.popover`, `bgSurface`, `borderDefault`) containing secondary & destructive actions separated by a hairline divider before red `Delete`.

---

## 3. Navigation Components

| Component | Web | Chrome | iPhone |
|---|---|---|---|
| **Primary Nav** | Centered pill bar: **`Library · Feeds · Projects · Podcasts`** (active Read = `#005FFE`, active Podcasts = dark violet) | Compact footer links: `Library · Feeds · Podcasts` | Native bottom **`TabView`** with SF Symbols (`Library · Feeds · Projects · Podcasts`) |
| **Podcast Sub-tabs** | 3-pill segmented bar: **`Episodes` · `Create (n)` · `Schedule`** | Collapsible inline creator only | Native segmented bar at top of `Podcasts` tab |
| **Global Capture** | **`+ Add`** pill button in top bar | Context-smart active-tab card | **`+`** circular button in top navigation bar (opens sheet) |
| **Inbox Trigger** | **Bell** icon with `#E11D48` unread count pill | Small unread dot next to avatar | **Bell** icon in top navigation bar |
| **Account Menu** | Avatar dropdown: *Profile · Language (EN/FR) · Admin · Sign out* | Avatar opens Web Profile | Avatar menu: *Profile · Language · Admin/Prompts · Sign out* |

---

## 4. Dialogs, Sheets & Notifications

- **`Modal` / `Sheet`:** `radius.modal (24px)`, `shadow.modal`, backdrop `rgba(15,23,42,0.45)` + blur; keyboard Esc closes; focus trapped on Web. iOS uses native `.sheet` with drag indicator.
- **`ConfirmDialog` (Replaces `confirm()`):** Title + 1-sentence consequence + `Cancel` (Secondary) + primary action (`Delete` in Danger red).
- **`Toast`:** Floating pill at bottom-center (`#0F172A` bg, `#FFFFFF` text, `radius.pill`, auto-dismiss 5s or manual close). Supports up to 2 action pills — e.g. Episode Ready toast: **`Play`** (dark violet) + **`Download`** (slate).
- **`Banner`:** Full-width rounded card (`radius.input`) for persistent inline errors (`dangerBg`) or informational notices (`blueSoft`).

---

## 5. Loading, Progress, Empty & Error States

- **Skeletons:** Rounded shimmer bars matching exact `BriefCard` anatomy (never blank white flashes).
- **Render Cold-Start State:** Calm pulsing Brief4you mark + *"Waking up your library… (first load can take up to a minute)"* — never styled as a red error.
- **Background Job Progress:** Inside `AudioPlayerCard` / `BriefCard`: stage label (`Writing script` → `Generating audio` → `Assembling`) + thin rounded progress bar in `gradient.audioAccent`.
- **Empty States:**
  - *Library empty:* Minimal cyan/violet line icon + *"Your library is clear"* + 3 quick-start pills (*Paste a YouTube link · Upload a PDF · Follow a feed*).
  - *Feeds empty:* *"+ Add a feed"* button directly in the empty card (never redirect users away!).
  - *Podcast queue empty:* Clear explanation + button to browse `Library`.
- **Error States:** Clear human message + **`Retry`** button (and explicit confirmation before any potentially re-billed retry!). Never expose raw stack traces or `debugSection` lines in user UI.

---

## 6. Copy Quick-Reference (Do / Don't)

| Don't Use (Old / Cryptic) | Use Instead (Plain Language) |
|---|---|
| `Links` / `From my RSS` / `Podcast` | `Library` / `Feeds` / `Podcasts` |
| `✓ Q · 02` or `✓ Queued · 02` | `✓ In podcast` (card) / `In podcast (2)` (filter chip) |
| `Private Podcast RSS Feed (Apple Podcasts / CarPlay)` | `Private Podcast Feed` — *"Listen in your favorite podcast app."* |
| `AI Analysis Complete!` | `Brief ready · 6 min saved` |
| `Add to podcast list` | `+ Add to podcast` |
| `confirm("Delete?")` / `alert(...)` | In-app `ConfirmDialog` / `Toast` |
