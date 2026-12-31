# Brief4you — Design System (`design.md`)

**Single source of truth** for visual identity, interaction patterns, components, and UI rules across **Web**, **Chrome Extension**, and **iPhone App** (`v3.0`).  
**Exact values:** [`design-tokens.json`](./design-tokens.json) (never duplicate hex codes in prose).  
**Pending store tasks:** [`release-checklist.md`](./release-checklist.md).

---

## 1. Brand Identity — *Violet, Light Grey & White*

- **Logos:**
  - **Long Wordmark (`Brief4you`):** Geometric `B` with embedded play triangle transitioning into calligraphic `rief4you`. Rendered in **white over the solid brand-violet header** on Web (`web/public/logo-wordmark-white.png`) and Chrome Extension (`web/extension/public/logo-wordmark-white.png`). A violet-on-transparent variant (`web/public/logo-wordmark-violet.png`) is available for light surfaces.
  - **Short Mark (`B`):** The `B` + play triangle alone, rendered in **white over a solid brand-violet background**. Used for compact/icon surfaces: Web `logo-b.png` / `favicon.png` / `apple-touch-icon.png`, Chrome Extension `icon16/32/48/128.png`, and iOS `BrandMark` / `AppIcon-1024`. Keep comfortable padding; never distort or place on busy photos.
- **Palette Grammar (Restraint & Clarity):**
  - **Primary Brand Violet (`brand.violet`):** Reserved for the **Web & Chrome top header bar**, **one primary CTA per screen** (`+ Add source`, primary play/save actions), and active icon/tab highlights.
  - **Soft Lavender (`brand.violetSoft` + `brand.violetBorder`):** Used for active filters, selected pills, playing podcast highlights, and subtle borders.
  - **Neutral Light Grey Canvas & Crisp White Surfaces (`theme.light` / `theme.dark`):** ~85% of every screen remains calm neutral light grey (`bgCanvas`) and white cards (`bgSurface`) so content leads.
  - **Semantic Status Colors:** Keep green (`success`), red (`danger`), and amber (`warning`) untouched for instant status scannability.
- **Signature Details:** Tabular mono timecodes (`06:14`, `4m read`), crisp pill CTAs, and clean icon segmented controls.

---

## 2. Navigation & Copy Rules

- **Primary navigation:** **`Library · Feeds · Projects · Podcasts`** on Web & iOS; compact footer links (`Library · Feeds · Podcasts`) in Chrome.
- **Header hygiene:**
  - **Web & Landing/Shared pages:** Solid brand-violet header bar with white long `Brief4you` wordmark, white nav labels, translucent white pill (`brand.headerPill`) for the active tab, white utility icons (Refresh, Notifications Bell), and white-ringed avatar menu. No duplicate `Admin` tab or plan badge in the top bar.
  - **Chrome Extension:** Slim solid brand-violet header bar with white long wordmark and translucent avatar button.
  - **iPhone App:** Clean native light header with the short white-`B`-on-violet `BrandMark`, violet active tab tint (`Theme.accent`), and native bottom `TabView` + docked `PlayerBar`.
- **Neutral wording:** Always say **`Private Podcast Feed`** — *"Listen in your favorite podcast app."* Never use proprietary app/platform names (`CarPlay`, etc.) in headings.
- **Plain-language copy (no cryptic abbreviations):**

| Don't Use | Use Instead |
|---|---|
| `Links` / `From my RSS` / `Podcast` | `Library` / `Feeds` / `Podcasts` |
| `✓ Q · 02` or `✓ Queued · 02` | `+ Add to podcast` → `✓ In podcast` (card) · `In podcast to create` + count pill (filter strip) |
| `Private Podcast RSS Feed (Apple Podcasts / CarPlay)` | `Private Podcast Feed` — *"Listen in your favorite podcast app."* |
| `AI Analysis Complete!` | `Brief ready` |
| `confirm("Delete?")` / `alert(...)` | In-app `ConfirmDialog` / `Toast` |

---

## 3. Reusable Component Specs

### Web Library Toolbar (2-Tier Hierarchy)
To avoid pill clutter above library content, separate **Actions & Search** from **Filters**:
- **Row 1 (Primary bar):** `[ + Add source ]` (solid violet primary CTA) · flexible search input (`Search title, PDF, project…`) · quiet ghost `Select` toggle · compact **3-icon segmented view switcher** (`List` / `Thumbnails` / `Gallery`, each with instant tooltip and `aria-label`).
- **Row 2 (Quiet filter strip):** Borderless horizontal filter tabs (`All · YouTube · PDF · Web · Feeds (n)`) separated by a subtle divider from `In podcast to create` (with headphone icon and tabular count badge). Only the active filter receives a soft lavender pill (`brand.violetSoft` + `brand.violetBorder`). Selecting `Feeds` surfaces subscribed RSS feeds right at the top instead of burying them at the bottom.

### Buttons & Controls
- Full pill shape (`radius.pill` / SwiftUI `Capsule()`). Variants: **Primary (Brand Violet)**, **Secondary (white surface + border)**, **Ghost / Quiet**, **Destructive (danger red)**.
- Press feedback: `scale(0.97)` on Web/Chrome; native spring/haptics on iOS. Minimum touch target: `44×44pt` (iOS), `36×36px` (Web/Chrome).

### Mandatory Instant Tooltips *(Web & Chrome)*
- **Every button, icon button, and action pill** on Web and Chrome MUST provide an instant accessible tooltip (`[data-tip]` CSS token, `150ms` hover/focus delay, `aria-label` on icon-only controls, `bgTooltip` / `textTooltip`). Tooltips MUST wrap cleanly (`white-space: normal`, `max-width: min(280px, 80vw)`) — never truncate with ellipsis. Never rely solely on native HTML `title`.

### Optimistic Updates, Edit Popups & Header Hygiene
- **Optimistic mutations everywhere:** Apply local updates at 0ms (rename, delete, project assignment, podcast queue toggle), merge only the returned record on success (avoid full reloads), and on error perform a **per-item rollback + non-blocking Retry toast**.
- **No permanent Refresh button:** Live SSE sync + optimistic updates + reconnect/foreground catch-up replace the manual Refresh button in Web and iOS headers (iOS keeps native pull-to-refresh).
- **Edit / Rename popups:** Clicking Edit/Rename on an item or project opens a **compact centered modal popup** (native `.alert` on iOS) so the list never shifts behind it, and temporarily highlights the target item in soft lavender.

### Core Cards
- **`BriefCard`:** `radius.card`, white surface (`bgSurface`), `1px solid borderDefault`. Shows: source icon + title → metadata & status → primary actions (`Read brief`, `+ Add to podcast` / `✓ In podcast`) + overflow/context actions (*Projects, Copy link/MD, Download PDF, Edit, Delete*).
- **`PodcastCard` & `PrivatePodcastFeedCard` (Light Violet-Accented):** White card (`podcast.cardBg`) with subtle lavender border (`podcast.cardBorder`), soft lavender hover/playing state (`podcast.cardPlayingBg` / `podcast.cardPlayingBorder`), crisp dark primary text, **solid brand-violet primary play/copy buttons**, and soft lavender metadata badges. *(Replaces the heavy dark-indigo cards from v2.0.)*

### Navigation, Dialogs & States
- **Podcast Sub-tabs:** **`Episodes · Create (n) · Schedule`** segmented pill bar on Web (neutral subtle track, solid violet active tab).
- **Dialogs & Toasts:** In-app `ConfirmDialog` (`role="alertdialog"`) replaces native `confirm()`; floating pill `Toast` offers explicit **`Play` / `Download`** (never surprise auto-download).
- **Loading & Cold Start:** Calm spinner + *"Waking up your library…"* on cold starts — never styled as a red error.
- **Empty & Error States:** Friendly action-oriented copy with an inline button (never redirect users to another tab just to add an item). Never expose raw debug dumps in UI.

---

## 4. Platform-Specific Guidelines

| Aspect | Web App (`web/src`) | Chrome Extension (`web/extension`) | iOS App (`ios/`) |
|---|---|---|---|
| **Header** | Solid violet bar + white long `Brief4you` wordmark | Minimal light header with clickable `logo-wordmark-violet.png` (opens Brief4you in a new tab; Chrome owns top title bar); Sign out in footer nav | Clean light native header + long violet `BrandWordmark` (also in `SignInView` & `ShareExtension`) |
| **Layout** | Responsive desktop (`max-width: 1160px`), sticky violet header, 2-tier library toolbar + right-aligned `TimeReclaimedBadge` | Narrow **320–420px** vertical side panel | Native bottom `TabView` (`Library · Feeds · Projects · Podcasts`) + docked `PlayerBar` + single-line `TimeReclaimedBadge` in filter strip |
| **Tokens** | `:root` CSS vars + `@media (prefers-color-scheme: dark)` in `styles.css` | Inherits `styles.css` tokens in `ext.css` | `Shared/Theme.swift` + `AccentColor` matching `design-tokens.json` |
| **Capture** | Unified `+ Add source` modal (auto-detects type) | Context-smart 1-CTA card (no URL above CTA, inline Violet Artisan with subtle moves, inline `+ Project` + `+ Add to podcast` row, direct `Import PDF` control, no Recent list) + duration contrast chip (`8m → ~2m brief`) + unified artisan progress | Share Extension (opaque `.systemBackground`, `BrandWordmark`, unified artisan) + zero-prompt clipboard banner (`Lien copié · Analyser` with shimmer/glow/haptic) + `brief4you://add` |
| **Icons** | Rounded-cap stroke SVG (`1.75–2px`) | Same SVG icon set | Valid **SF Symbols** (never AI sparkle icons) |

### Tiered Micro-Delight & Sharing Surfaces
- **Violet Artisan (`MicroDelight.tsx` / `Shared/MicroDelightViews.swift` / `extension/src/youtube.ts`):** Compact animated violet character matched to each stage (`digging`, `distilling`, `carving`, `writing`, `recording`, `assembling`). Includes a sympathetic **`SadArtisan`** variant shown when a web page lacks readable text or blocks automated reading (friendly *"Oops…"* message instead of a red error). On YouTube watch pages, the **Make my Brief** pill sits directly on the title row right after `<h1>` in brand violet (`#5722B8`) with a miniature inline Violet Artisan performing subtle random idle moves (`wave`, `blink`, `tilt`, `hop`, `spark`, `glance`) and pausing when the tab is hidden. Never stack duplicate spinners beside the artisan card.
- **Per-Brief Time Reclaimed & Source View:** Inside an analysis, a subtle Time Reclaimed pill (`~Xm saved`) appears **only** when saving ≥ 2 min and ≥ 40% vs. the cleaned original, with a hover `[data-tip]` showing original word count, brief word count, and time saved. Cleaned web article text and PDF Markdown transcripts (including image OCR/descriptions) are viewable/copyable via `SourceTextModal` (`GET /api/links/{id}/source-text`); YouTube transcripts remain hidden and ground video chat instead.
- **Spark Bursts:** Subtle violet shimmer + small spark ring on routine brief completion; celebratory multi-color burst (+ success haptic on iOS) on completed podcasts, project syntheses, and Time Reclaimed milestones. Always disabled under `prefers-reduced-motion` / `accessibilityReduceMotion`.
- **1-Tap Insight Card Studio:** Triggered dynamically from any `analysis.sections` item (future-proof for new prompts). Defaults to **Brand Violet + `16:9` (X)** with `1:1` (LinkedIn) and `4:5` (Mobile) layouts, 4 themes, editable text, and subtle footer **`Inspired by: <source> · Briefed with Brief4you`**.

---

## 5. Rules for Future UI Development
1. **Never hardcode hex colors** — always reference `design-tokens.json` CSS vars / `Theme`.
2. **Respect Light & Dark Mode** and `prefers-reduced-motion` on every new component.
3. **Every Web & Chrome button gets an instant `[data-tip]` tooltip** and `aria-label` (for icon-only controls).
4. **Zero native browser dialogs** (`alert()`, `confirm()`, `prompt()`).
5. **Cross-platform consistency:** Keep **`Library · Feeds · Projects · Podcasts`**, **`Private Podcast Feed`**, and plain-language labels aligned across Web, Chrome, and iOS.
