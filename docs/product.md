# Brief4you — Product Requirements

**Scope:** Web app, Chrome extension, and iPhone app (+ Share Extension).  
**Related:** [`architecture.md`](./architecture.md) · [`database.md`](./database.md) · [`design.md`](./design.md) · [`release-checklist.md`](./release-checklist.md)

## 1. Vision & Problem

Brief4you helps people save, understand, and revisit **YouTube videos, PDFs, web articles, and followed feeds** from any device. Saved content is turned into structured briefs (in English or French), timestamped video chapters, searchable projects, and private narrated podcasts.

**Core goals:**
- Minimize steps to capture a video, PDF, article, or feed from Web, Chrome, or iPhone.
- Surface concise briefs (summary, key ideas, conclusion, configurable sections) and clickable chapters immediately.
- Organize sources across reusable **Projects** with combined synthesis.
- Turn any selection of briefs — or scheduled feed updates — into a **Private Podcast Feed**.
- Keep one synced library across all three client surfaces.

## 2. User Roles

| Role | Primary Needs | Surfaces |
|---|---|---|
| **Signed-out visitor** | Understand the product quickly (interactive preview + live cached brief) and sign in | Web landing page, Chrome panel, iOS sign-in |
| **User (`free`)** | Save, read, chat, organize into projects, follow feeds, create/schedule podcasts | Web, Chrome, iPhone |
| **Admin (`admin`)** | Configure prompts, editable UI texts (EN/FR with history), display settings, extension copy, and per-plan policies | Web Admin menu & iOS Prompts |
| **Owner (`owner`)** | Manage pricing, cost visibility, and user roles | Web Admin menu |

## 3. Navigation & Core Capabilities

Primary navigation across Web and iOS is **`Library · Feeds · Projects · Podcasts`**.

- **Library:** Unified `+ Add` capture (YouTube, PDF, web article, feed), List / Thumbnails / Gallery views, search & type filters, multi-select bulk actions (Web), video & PDF readers, document chat, Copy Markdown, unlisted shareable briefs (`/s/<slug>` for video/web), **canonical Time Reclaimed pill** (`This month` / `All time`, AI briefs + podcasts, deduplicated), **1-Tap Insight Card Studio** (PNG export for X, LinkedIn, WhatsApp from any section), and on iOS a **zero-prompt Clipboard Auto-Detect Banner** + **`brief4you://add`** Back Tap / Action Button deep link.
- **Feeds:** Auto-discovered RSS/Atom/YouTube channel subscriptions using a *new posts only* engine, chronological reader overlay, on-demand AI summaries.
- **Projects:** Many-to-many collections (deleting a project never deletes library items) with their own language (inheriting the owner's profile language on creation, switchable via quick country flag buttons without bulk translation), combined project synthesis in the project language, and scoped feeds. Briefs added to a project with a different language auto-translate in the background; switching a project's language translates briefs lazily when opened.
- **Podcasts:** Three sub-tabs — **`Episodes`** (light violet-accented player + neutral **`Private Podcast Feed`** XML URL + **on-the-fly topic podcast** creator with optional voice dictation, compact duration/flag-language/narrator/speed popup), **`Create`** (cross-project queue + cost estimate + voice/style/speed/provider options), and **`Schedule`** (local-timezone daily auto-podcasts with overflow prioritization). On-the-fly topic podcasts use pure model knowledge on the `free` plan and Gemini + Google Search grounding on paid/`admin`/`owner` plans (`topic_podcast_search_plans`). Speech speed offers five presets (`0.8×`, `0.9×`, `1×`, `1.1×`, `1.2×`), persisted locally across sessions. On iOS, the widget's Mic button deep-links to `brief4you://create-podcast?voice=1` to open native on-device speech-to-text immediately.
- **Tiered Micro-Delight:** Animated violet artisan characters matched to each processing stage (`digging`, `distilling`, `carving`, `writing`, `recording`, `assembling`) across Web, Chrome Extension, iOS, and iOS Share Extension, plus subtle violet shimmer/sparks on routine briefs and celebratory multi-color spark bursts (+ haptics) on completed podcasts, project syntheses, and Time Reclaimed milestones.
- **Inbox / Messages:** Unread notification bell for scheduled podcast runs, errors, and alerts.
- **Account & Admin:** Profile language & preferred languages (`en`, `fr`, plus future ISO locales with `en` fallback on missing UI texts), single-screen first-login onboarding (inherited language + preferred languages with 1 default, multi-select mobile & desktop browser platforms with auto-detection), landing page header flag switcher, quick flag switching & on-demand brief translation on every brief, daily analysis usage, app/server version visibility, permanent **in-app account deletion** (`DELETE /api/me`), Admin **`Performance`** diagnostics tab (live p50/p95 API latency, SQL query counts per endpoint, on-demand Neon DB ping probe, pool/memory stats, and automated bottleneck hints), Admin **`Texts`** editor (EN/FR copy by platform & screen, sticky save bar, per-field revision history, ETag-cached delivery, and live SSE sync to Web, Chrome Extension, and iOS), Admin **`Languages`** tab (anonymous demand volume by platform & live UI translation coverage), and Admin **`RSS & plans`** policies (eager summarization, retention, auto-podcasts, and **auto-analyze on capture**).

## 4. Non-Functional Requirements

- **Privacy & Ownership:** Libraries, PDFs, feeds, projects, and podcasts are strictly private per account. Shared video transcripts/analyses are keyed by video ID + language + prompt set and never add items to another user's library.
- **Security:** Google / Neon Auth sign-in with PKCE one-time codes for Chrome/iOS and SHA-256 hashed Bearer app tokens. Legacy `X-API-Key` access is disabled. Login-protected PDFs in Chrome require explicit per-file user confirmation.
- **Cost Transparency:** Per-user daily limits for new analyses/chapters (admins exempt), monthly podcast budget cap, explicit confirmation before retrying potentially re-billed jobs, and Admin-configurable `auto_analyze_capture_plans`.
- **Reliability:** Render free-tier cold starts show calm waiting states rather than errors. Failed analyses never discard saved links.
- **Localization:** English and French across UI and generated briefs/chapters.
- **Out of Scope:** Downloading/extracting YouTube video streams (uses the official player); scripting Chrome's built-in PDF viewer pages.
