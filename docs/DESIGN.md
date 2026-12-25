# Brief4you — Cross-Platform Design System (`DESIGN.md`)

**Version:** 2.0.0  
**Last updated:** 2026-12-24  
**Status:** **Single source of truth** for future design & implementation. *No existing application screens have been refactored yet.*  
**Companion files:**
- Machine-readable tokens: [`design-tokens.json`](./design-tokens.json)
- Component catalogue & platform rules: [`COMPONENT_CATALOGUE.md`](./COMPONENT_CATALOGUE.md)
- Canonical logo (Logo A): [`../frontend/public/logo.svg`](../frontend/public/logo.svg) — active logo is **Logo B** (`../frontend/public/logo-b.png`).

---

## 1. Decision Log (All Decisions Locked in This Conversation)

| # | Area | Locked Decision | Why |
|---|---|---|---|
| D1 | **Brand Direction** | **Direction 04 — *The Brief Ribbon*** (+ tabular mono timecodes & tactile podcast buttons) | Preserves Brief4you's rounded cyan→blue→violet identity; blue = Read/Watch, violet = Listen/Podcast. |
| D2 | **Primary Navigation** | **`Library · Feeds · Projects · Podcasts`** on Web & iOS (and footer links in Chrome). | Eliminates naming drift (`Links`/`Library`, `Podcast`/`Podcasts`, double "RSS"). |
| D3 | **Neutral Audio Feed Wording** | **`Private Podcast Feed`** — *"Listen in your favorite podcast app."* **No proprietary names** (`CarPlay`, etc.). | Clear, durable, avoids App Store Guideline 5.2 / entitlement issues. |
| D4 | **Auto-Analyze on Capture** | **Admin-configurable policy** inside `AdminPage.tsx` → **`RSS & plans`** (alongside `eager_mode_allowed`, `eager_plans`, `auto_podcast_plans`). | Balances instant convenience vs. API cost per plan tier without cluttering user settings. |
| D5 | **No Surprise Downloads** | Remove silent auto-download when a podcast finishes on Web. Show a toast with **Play** and **Download**. | Respects user intent and avoids stray files. |
| D6 | **85 / 15 Daylight Rule** | Keep ~85% of reading/library screens airy daylight white / `#F7F9FC` (or calm slate `#0B0F1A` in Dark Mode). Reserve blue & dark-violet surfaces for mode accents, active states, and audio players. | Calm, high-craft consumer media aesthetic — zero generic glowing AI SaaS clichés. |
| D7 | **Store Readiness Backlog** | Track until submission: in-app **Delete Account** (Apple 5.1.1(v)), **Sign in with Apple** (Apple 4.8), remove legacy iOS API-key fallback, remove Share Extension `debugSection`, crisp 1024×1024 `AppIcon`, Chrome Web Store permission justifications. | Prevents store rejections while keeping dev velocity high. |
| D8 | **Header & Admin Hygiene** | Remove duplicate `Admin` tab from Web top nav (keep inside avatar menu). Remove `Free`/`Admin`/`Owner` badge from top bar (keep inside Profile). Add **Notifications Bell** (Messages/Inbox). | Cleaner header & better discovery of scheduled podcast notifications. |
| D9 | **Dark-Violet Audio Readers** | **Invert light/dark violet on podcast readers & audio bars:** deep violet gradient (`#2E0C7A → #4314A3 → #1B0649`), crisp `#FFFFFF` titles, `#DDD6FE` metadata, **white play/pause buttons** (`#3B1294` glyph), luminous white→lavender played waveform, `rgba(255,255,255,0.28)` unplayed bars. | Instant visual separation between reading cards and listening cards. |
| D10 | **Logo B Direction** | **Logo B** (continuous monoline cyan→blue→violet "B" with centered play triangle) is selected over Logo A for the redesign. **User will provide final official Logo B SVG + PNG** before coding begins. | Sharper at small sizes (16px favicon, Chrome toolbar, iOS header). |
| D11 | **Plain-Language Queue Labels** | **Ban cryptic labels like `Q·2` or `Queued · 02`.** Use self-explanatory copy: **`+ Add to podcast`** → **`✓ In podcast`** on cards/extension, and **`In podcast (2)`** on the Library filter chip. | Users immediately understood what the button does — zero guesswork. |
| D12 | **Mandatory Instant Tooltips** | **Every button, icon button, and action pill** on **Web and Chrome Extension** MUST provide an **instant custom tooltip** (~150ms hover/focus delay, `aria-describedby`, styled with high-contrast tooltip tokens) explaining what the button does. | Eliminates ambiguity across every control without cluttering the UI with extra text. |
| D13 | **Light & Dark Themes** | Define first-class **Light** (default) and **Dark** theme tokens across all three platforms, honoring `prefers-color-scheme` and iOS system appearance. Dark-violet audio cards remain rich dark violet in both themes. | Future-proof, accessible, comfortable night reading & listening. |

---

## 2. Color System

All exact hex values live in [`design-tokens.json`](./design-tokens.json).

### A. Brand & Mode Grammar
- **Read / Watch / Capture (Blue):** Cyan `#00DCFF` → Sky `#0A84FF` → **Primary Blue `#005FFE`** → Cobalt `#0440F6`
- **Listen / Podcast / Audio (Violet):** **Violet `#6C28FC`** → Mid `#8B34FD` → Magenta `#A114FC`
- **Dark-Violet Audio Readers:** `linear-gradient(135deg, #2E0C7A 0%, #4314A3 55%, #1B0649 100%)` with `#6D28D9` border and white play controls.

### B. Light vs. Dark Theme Surfaces
| Role | Light Theme | Dark Theme |
|---|---|---|
| Canvas background | `#F7F9FC` | `#0B0F1A` |
| Reading Card surface | `#FFFFFF` | `#131927` |
| Subtle pill track / chip | `#F1F5F9` | `#1C2436` |
| Primary text | `#0F172A` | `#F1F5F9` |
| Secondary text | `#334155` | `#CBD5E1` |
| Muted metadata | `#5B6576` | `#94A3B8` |
| Hairline border | `#E2E8F0` | `#242F45` |
| Tooltip surface / text | `#0F172A` / `#FFFFFF` | `#F8FAFC` / `#0F172A` |

### C. Semantic Colors
- **Success:** `#15803D` (light bg `#DCFCE7`, dark bg `#14532D`, dark text `#BBF7D0`)
- **Warning:** `#9A6700` (light bg `#FEF3C7`, dark bg `#78350F`, dark text `#FDE68A`)
- **Danger:** `#CF222E` (light bg `#FFEBE9`, dark bg `#7F1D1D`, dark text `#FECACA`)
- **Unread Notification Badge:** `#E11D48`

*(Contrast requirement: all body text ≥ **4.5:1**, large headings and UI icons ≥ **3:1**.)*

---

## 3. Typography & Type Scale

- **Display & Wordmark:** `Plus Jakarta Sans` (Web/Chrome) / `SF Pro Rounded` (iOS) — tight tracking (`-0.02em` to `-0.025em`). Wordmark: **`Brief`** (primary ink) **`4`** (`#005FFE`) **`you`** (`#6C28FC`).
- **UI & Reading Body:** `Inter` / system sans (Web/Chrome) / `SF Pro` (iOS) — body line-height **`1.6`** for comfortable PDF/article reading.
- **Timecodes & Counters:** `JetBrains Mono` / `SF Mono` with `font-variant-numeric: tabular-nums`.

| Token | Size | Weight | Line Height | Usage |
|---|---|---|---|---|
| `displayLg` | `32px` | 800 | `1.15` | Landing hero headline |
| `titleLg` | `24px` | 800 | `1.20` | Page title (`Library`, `Podcasts`) |
| `titleMd` | `19px` | 700 | `1.30` | Brief card title, modal title |
| `titleSm` | `16px` | 700 | `1.35` | Section / audio card title |
| `body` | `15px` | 400 | `1.60` | Brief summary & reader prose |
| `bodySm` | `13.5px` | 500 | `1.50` | Secondary copy, menu items, Chrome body |
| `label` | `12px` | 700 | `1.20` | Pill buttons, tabs, filter chips |
| `monoChip` | `11.5px` | 700 | `1.20` | Timecode pills (`06:14`, `4m read`) |
| `micro` | `10.5px` | 700 | `1.20` | Tracked uppercase eyebrows |

---

## 4. Spacing, Radius & Elevation

- **Spacing (4px base grid):** `4 · 8 · 12 · 16 · 20 · 24 · 32 · 40 · 48 · 64px`
  - Card internal padding: **`20px`** (Web), **`14px`** (Chrome), **`16px`** (iOS)
  - Gap between cards: **`12–16px`**
  - Minimum touch target: **`44×44pt`** (iOS), **`36×36px`** (Web/Chrome icon buttons)
- **Border Radius:**
  - Cards: **`20px`** · Modals/Sheets: **`24px`** · Popovers/Menus: **`16px`** · Inputs: **`12px`**
  - Buttons, Nav Pills, Filter Chips, Badges, Tooltips: **`999px`** (`Capsule()` on iOS)
- **Elevation:**
  - Cards rely on **1px hairline borders + ultra-soft shadow** (`0 6px 20px rgba(15,23,42,0.04)` light; `0 8px 24px rgba(0,0,0,0.28)` dark).
  - Dark-violet audio cards carry a richer violet-tinted shadow (`0 10px 28px rgba(27,6,73,0.22)`).

---

## 5. Icons, Illustrations & Logo Rules

- **Logo:** Use the official **Logo B** PNG assets (`frontend/public/logo-b.png`, `favicon.png`, extension icons, iOS `BrandMark` & `AppIcon-1024`). Never redraw, stretch, recolor, or place on busy photo backgrounds. Keep a minimum clear-space margin equal to 25% of icon width.
- **UI Icons:** Rounded-cap stroke icons (`1.75–2px` stroke, `stroke-linecap: round`, `stroke-linejoin: round`) — Lucide-style on Web/Chrome and **SF Symbols (rounded)** on iOS. **Never use generic AI sparkle icons.**
- **Illustrations / Empty States:** Minimal geometric line art matching the cyan/blue/violet stroke language — calm, airy, never cluttered cartoon characters.

---

## 6. Motion, Transitions & Feedback

- **Standard easing:** `cubic-bezier(0.22, 1, 0.36, 1)` (organic, matches Logo B's curves).
- **Durations:** Hover/Tooltip `120ms` · Chips/Toggles `180ms` · Cards/Sheets `240ms` · Modal/Player `320ms`.
- **Tactile press:** `scale(0.97)` on button press; spring detent on iOS.
- **Accessibility:** Always wrap non-essential animations in `@media (prefers-reduced-motion: reduce)` / SwiftUI `accessibilityReduceMotion`.
- **Feedback rules:**
  - **No native browser `alert()`, `confirm()`, or `prompt()`.** Use Brief4you in-app dialogs and pill toasts.
  - **Instant Tooltips (D12):** Every interactive button/control on Web & Chrome triggers a crisp tooltip after `150ms` hover or keyboard focus explaining its exact action (e.g., *"Add this brief to your podcast queue"*).

---

## 7. Platform-Specific Implementation Guidelines

| Principle | Web App (`links-app/frontend`) | Chrome Extension (`frontend/extension`) | iPhone App (`MyTestApp`) |
|---|---|---|---|
| **Layout** | Desktop-first responsive (`max-width: 1120px`), sticky header, pill nav | Narrow **320–420px** vertical side panel, single column | Native **SwiftUI** `TabView` (bottom thumb zone), safe-area aware |
| **Shared tokens** | CSS custom properties generated from `design-tokens.json` in `styles.css` | Same CSS token file imported into `ext.css` | Swift constants in `Shared/Theme.swift` matching `design-tokens.json` |
| **Controls** | Pill buttons + `⋯` menu + **instant tooltips on every button** | Compact pill buttons + `More options` disclosure + **instant tooltips** | Native swipe actions, context menus, `.searchable`, haptics, VoiceOver labels |
| **Audio Player** | Dark-violet inline player card + toast (`Play` / `Download`) | Compact dark-violet status pill (`✓ In podcast`) + `Open in Web` | Persistent dark-violet **mini-player bar** docked above `TabView` |
| **Capture** | Unified `+ Add` modal (auto-detects type) | Context-smart single primary card + protected-PDF confirmation | Compact `+` sheet (no permanent form card) + Share Extension |

---

## 8. Rules for Future UI Development (PR & AI Agent Checklist)

1. **Never hardcode hex colors** in components (`#dde3ec`, `#1a7f37`, `Color(hex: ...)` inline). Always reference tokens from `design-tokens.json` / `Theme`.
2. **Respect mode grammar:** Blue (`#005FFE`) = Read/Watch/Capture · Dark Violet (`#2E0C7A → #4314A3`) = Audio/Podcasts/Player.
3. **Never add cryptic abbreviations** (`Q·2`, `RSS` for outbound feed, `AI done`). Use plain language (`In podcast (2)`, `Private Podcast Feed`, `Brief ready`).
4. **Every Web & Chrome button MUST have an instant tooltip** explaining what clicking it does (and `aria-label` for icon-only buttons).
5. **Max 2 primary actions visible per Brief card** (`Read brief` + `+ Add to podcast`). Everything secondary goes in `⋯`.
6. **Zero native dialogs:** No `alert()`, `confirm()`, or `prompt()` in Web/Chrome code.
7. **No duplicate global nav controls:** Keep `Admin` inside the avatar menu; keep `Bell` for Inbox; keep plan badges in Profile.
8. **Respect Dark Mode & Reduced Motion** on every new component.
9. **Check cross-platform parity:** When adding a user-facing concept, update Web, Chrome, and iOS naming together using **`Library · Feeds · Projects · Podcasts`**.

---

## 9. Pending External Setup & Release Checklist *(Bring Up Before Store Launch)*

### Completed on 2026-12-25 (`links-app@412bac4`, `MyTestApp@c49432f`)
- [x] Brief Ribbon tokens, Logo B PNGs (Web, Chrome, iOS), dark-violet audio readers, `Library · Feeds · Projects · Podcasts`, neutral `Private Podcast Feed` copy (no `CarPlay`).
- [x] Web: Bell icon, header hygiene, `Podcasts` 3 sub-tabs, instant `[data-tip]` tooltips, Dark Mode CSS, in-app Delete `ConfirmDialog`, updated landing copy, enriched `ProfilePage`, repackaged Chrome extension zip, updated Chrome tab favicon (`/favicon.png?v=b`).
- [x] Chrome Extension: single-CTA normal webpage card + collapsed `More options`, obeys `me.auto_analyze_on_capture`.
- [x] iOS: native bottom `TabView`, dark-violet `Private Podcast Feed` card, Share Extension `debugSection` removed, `autoAnalyzeOnCapture` decoded.
- [x] Admin toggle for **Auto-analyze on capture** (`AdminPage` → `RSS & plans` → Section 4, stored in `AppMeta` JSON, zero migration).
- [x] In-app **Delete Account** (`DELETE /api/me`, Web `ProfilePage`, iOS `ProfileView` — Apple Guideline 5.1.1(v)).
- [x] Legacy shared `X-API-Key` fallback disabled in `backend/app/auth.py`.

### Still Pending (Your Action Before App Store / Public Launch)
- [ ] **Sign in with Apple (Apple Guideline 4.8):**
  1. In **Apple Developer Portal**, enable **Sign in with Apple** on your `MyTestApp` App ID (and create a Services ID / key if Neon Auth asks for it).
  2. In **Xcode** → `MyTestApp` target → **Signing & Capabilities** → **`+ Capability`** → add **Sign in with Apple**.
  3. Enable **Apple** as a sign-in provider in **Neon Auth**.
  4. Then tell the assistant to wire the **Sign in with Apple** button into `SignInView.swift` and `/mobile-login`.
- [ ] **Rotate / delete `API_KEY` on Render:** The backend no longer accepts it (`auth.py`), so you can safely remove `API_KEY` from Render environment variables.
- [ ] **Manual device checks:**
  - Rebuild & run `MyTestApp.xcodeproj` in **Xcode** (verify Logo B icon, bottom `TabView`, dark-violet `Private Podcast Feed`, Delete Account dialog).
  - Reload the unpacked extension from `brief4you-chrome-extension.zip` in `chrome://extensions` (verify Logo B toolbar icon, single-CTA webpage card, `auto_analyze_on_capture`).
- [ ] **Chrome Web Store submission (optional):** Provide one-line justifications for `optional_host_permissions` (`https://*/*`, `http://*/*` — user-confirmed protected PDF fetch) and confirm Privacy Policy URL.
- [ ] **Rebuild root store zip if needed:** `brief4you-chrome-extension-store.zip` in the `xcode/` root is still from Dec 23.
