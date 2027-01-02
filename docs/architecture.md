# Brief4you — System Architecture

**Production API / Web App:** `https://brief4you-1.onrender.com`  
**Repository:** `Jackkk/brief4you` (monorepo: `backend/`, `web/` + `web/extension/`, `ios/`, planned `android/`)
**Related:** [`product.md`](./product.md) · [`database.md`](./database.md) · [`design.md`](./design.md) · [`release-checklist.md`](./release-checklist.md)

## 1. System at a Glance

![Brief4you system architecture](./assets/system-architecture.svg)

All three client surfaces talk to the same FastAPI HTTPS API. Clients never connect directly to PostgreSQL, object storage, Gemini, TranscriptAPI, or Fish Audio.

- **Web app (`web/src`):** React + TypeScript + Vite, served by FastAPI from `web/dist`.
- **Chrome extension (`web/extension`):** Manifest V3 side panel, service worker, and YouTube watch-page content script reusing `web/src/api.ts` and UI components. Built to `web/dist-extension` and packaged at `web/public/downloads/brief4you-chrome-extension.zip`.
- **iPhone app & Share Extension (`ios/`):** SwiftUI app (`Brief4you.xcodeproj`) with shared App Group Keychain token so the Share Extension saves URLs directly via the API.
- **Android app (`android/`):** Planned Kotlin / Jetpack Compose client using the same API and SSE contract.

## 2. Core Workflows

### YouTube Save, Analysis & Chapters
![YouTube analysis and chapters flow](./assets/video-analysis-flow.svg)

- `POST /api/links` canonicalizes YouTube URLs by video ID to deduplicate entries per user.
- Shared analyses are cached by `(video_id, language, prompt_set)` and `(url_hash, language, prompt_set)` for web articles; private PDF analyses are cached per `(document_id, language, prompt_set)` in `document_analyses`. Missing transcripts/analyses call TranscriptAPI + Gemini (`gemini._ask()` retries transient `429`/5xx/timeout/network failures silently up to **3 retries (4 attempts total)** with `2s`/`5s`/`10s` backoff; permanent config/4xx errors fail immediately; HTTP 200 responses with empty or omitted prompt sections succeed cleanly without error across all LLM calls). On-demand translation (`POST /api/links/{id}/translate`) translates an existing brief instead of re-reading the source and caches the result.
- Podcast creation defaults to the single common project's language when all selected sources belong to one project, otherwise the user's profile language. `podcast_voice.py` scopes voice environment variables (`GEMINI_TTS_VOICE_*`, `FISH_VOICE_*`) to their matching locale prefix (or English by default), and `podcast_script.py` validates generated segments for foreign-language leakage before TTS.
- When `analyze_in_background: true` is passed to `POST /api/links` (used by the iOS Share Extension), the link is committed and returned immediately (`analysis_status: "none"`) while transcript + Gemini analysis + chapters run in a FastAPI `BackgroundTasks` worker, broadcasting SSE `events.notify(user.id, "links", "projects", "me")` when done.
- Chapters run asynchronously after analysis (`pending` → polled GET), preferring valid creator chapters before timestamped transcript proposals.
- Auto-analyze on capture (Chrome & iOS Share Extension) is controlled per plan by Admin **`auto_analyze_capture_plans`** (`GET /api/me` → `auto_analyze_on_capture`).

### PDF & Web Article Import
- Local PDF uploads, public URLs, and confirmed browser-cookie PDF uploads extract text, store originals privately in S3-compatible object storage (Cloudflare R2 in production), and analyze privately per owner. Scanned PDFs within limits use Gemini visual reading.
- Web articles use SSRF-safe fetching (`safe_fetch.py` + `article.py`). Unlisted shareable briefs (`/s/<slug>`) cover video & web articles only.

### Feeds (RSS & YouTube Channels)
- `youtube_data_api.py` provides an optional YouTube Data API v3 connector (`YOUTUBE_DATA_API_KEY`) using low-cost endpoints only (`channels.list` once per channel cached in memory, `playlistItems.list` for latest uploads, and batched `videos.list` to skip upcoming live streams; never calls `search.list`). Trips a 15-minute cooldown on `quotaExceeded` / rate-limit errors.
- `feed_discovery.py` auto-discovers RSS 2.0, Atom, HTML `<link rel="alternate">`, bare `@handle`, and YouTube `@handle` / `/channel/UC...` feeds, preferring `youtube_data_api.py` when configured and falling back transparently to `feeds/videos.xml` RSS XML.
- `feed_service.py` runs a *new posts only* engine with configurable retention, optional eager summarization, and on-demand Gemini summaries; YouTube feed polls use `youtube_data_api.py` first with automatic RSS XML fallback.

### Podcasts & In-App Scheduler
- Users queue items across projects (`podcast_queue.py`) or pick a project. `podcast_worker.py` runs in-process inside FastAPI to script (Gemini), synthesize (Gemini TTS or Fish Audio), assemble MP3 chunks in private object storage, and expose a short-lived signed audio URL plus a revocable **`Private Podcast Feed`** XML endpoint (`/api/podcasts/feed/{token}.xml`).
- `scheduler.py` evaluates local-timezone schedules every 60 seconds, prioritizes overflow posts, and posts completion/alert items into `user_messages` (displayed in the Bell inbox).

### Live Cross-Client Auto-Refresh (SSE)
- **Backend (`events.py`):** Thread-safe in-memory per-user pub/sub hub (`GET /api/events`, `text/event-stream`). Validates the Bearer token in a short-lived `SessionLocal()` block and closes the DB session *before* returning `StreamingResponse` (zero held DB connections, zero DB queries while waiting). Emits `event: connected`, `event: change` with `{"domains":[...]}`, and `: ping` heartbeats every 25s.
- **Domains:** `"links"`, `"projects"`, `"rss"`, `"podcasts"`, `"queue"`, `"messages"`, `"me"`, `"texts"`. Every user-data mutation route and background worker (`podcast_worker.py`, `feed_service.py`) calls `events.notify(user_id, *domains)` right after `db.commit()`; global UI copy updates broadcast to all connected clients via `events.notify_all("texts")`.
- **Clients & Render free-tier sleep guard:**
  - **Web (`web/src/events.ts`, `App.tsx`) & Chrome Extension (`SidePanel.tsx`, `ItemView.tsx`):** Stream via `fetch()` with `Authorization: Bearer`, coalesce bursts over 250ms, and perform **silent** domain-only refreshes (no spinners, no error banners, preserving modals/players/forms). Streams close automatically when `document.hidden` is true or after 5 minutes of inactivity so Render free tier can still sleep, reconnecting with a silent catch-up refresh on return.
  - **iOS (`EventStream.swift`, `AppModel.swift`, `MainView.swift`) & Share Extension (`AppGroup.swift`, `ShareView.swift`):** Stream via `URLSession.shared.bytes` while `scenePhase == .active` and stop immediately on `.background` / `.inactive`. `ShareView.swift` writes `AppGroup.markExternalMutation()` so returning to the main app refreshes immediately even within cooldown.
- **Rule for future features:** Any new feature that creates, updates, or deletes user-visible data MUST call `events.notify(user_id, ...)` after `db.commit()` (adding a new domain to `events.py` + `events.ts` + `AppModel.swift` if needed) and wire silent refresh handlers on all affected clients.

## 3. Authentication & Security

- **Web:** Google sign-in via Neon Auth JWT exchanged at `POST /api/auth/session` for a 365-day SHA-256-hashed app token (`lk_...`). App token lookups use a thread-safe 60 s in-memory cache (`auth.py`, invalidated on logout, profile update, role change, and account deletion) to avoid redundant DB round-trips per request.
- **Chrome & iPhone:** One-time authorization code + PKCE S256 via `/mobile-login` → `/api/auth/mobile/authorize` → `/api/auth/mobile/token`.
- **Legacy `X-API-Key` fallback is disabled** in `backend/app/auth.py`.
- **Account deletion:** `DELETE /api/me` permanently removes all user-owned data while preserving shared video caches.
- **Roles:** `owner` (pinned by `OWNER_EMAIL`), `admin`, and `user`.

## 4. Source Map

### Backend (`backend/app`)
- `main.py` — FastAPI app, lifecycle, CORS, static serving, health/version endpoints.
- `auth.py`, `auth_routes.py` — Neon JWT verification, app tokens, PKCE mobile/extension auth, `DELETE /api/me`.
- `routes.py`, `player_routes.py`, `document_routes.py`, `chat_routes.py`, `share_routes.py`, `stats_routes.py`, `events.py` — Links, projects, prompts, chapters, PDFs, chat, public share pages, canonical Time Reclaimed stats (60 s per-user in-memory cache), live SSE sync hub.
- `feed_discovery.py`, `feed_service.py`, `feed_routes.py`, `youtube_data_api.py` — RSS/YouTube channel discovery (hybrid YouTube Data API v3 + RSS XML fallback) & stream engine.
- `podcast_routes.py`, `podcast_queue.py`, `podcast_worker.py`, `podcast_script.py`, `rss_routes.py`, `scheduler.py`, `tts.py`, `storage.py`, `budget.py` — Podcasts, private feed XML, scheduler, TTS, storage, budget.
- `admin_routes.py`, `admin_settings.py`, `usage.py`, `perf.py` — Role management, cost metering, pricing overrides, per-plan policies (`eager_mode_allowed`, `retention_days`, `auto_podcast_plans`, `auto_analyze_capture_plans`), and in-memory HTTP/SQL performance telemetry (`X-Response-Time-Ms`, `X-SQL-Count`, DB ping probe, pool & RSS diagnostics).
- `text_service.py`, `text_routes.py`, `data/ui_texts_seed.json` — Editable UI texts organized by platform and screen, thread-safe in-memory override cache + ETag versioning, bounded per-field history (20 revisions), and SSE `"texts"` broadcast.
- `models.py`, `schemas.py`, `migrations.py`, `database.py` — See [`database.md`](./database.md).

### Web & Chrome (`web/`)
- `src/App.tsx`, `src/api.ts`, `src/events.ts`, `src/types.ts`, `src/auth.ts`, `src/i18n.tsx`, `src/timeReclaimed.ts`, `src/styles.css` — `App.tsx` uses non-blocking independent tab hydration, stale-while-revalidate `localStorage` caching for `links` and `projects` (cleared on sign-out), and `ArtisanProgress` (`useLibraryLoadingSteps`) while opening the library.
- `src/components/` — `SignIn.tsx`, `AddSource.tsx`, `LinkList.tsx`, `LinkAnalysis.tsx`, `MediaViewer.tsx`, `ChatPanel.tsx`, `RssStreamPage.tsx`, `ProjectsPage.tsx`, `PodcastPage.tsx`, `MessagesPage.tsx`, `ProfilePage.tsx`, `AdminPage.tsx`, `PerformanceAdminPage.tsx`, `TextsAdminPage.tsx`, `SharedBriefPage.tsx`, `LegalPage.tsx`, `AboutModal.tsx`, `MicroDelight.tsx`, `TimeReclaimedBadge.tsx`, `InsightCardModal.tsx`.
- `extension/src/` — `SidePanel.tsx`, `ItemView.tsx`, `background.ts`, `youtube.ts`, `auth.ts`, `session.ts`, `ext.css`.

### iPhone (`ios/`)
- `Brief4you/Views/` — `MainView.swift` (native bottom `TabView`), `LibraryView.swift` (includes zero-prompt clipboard banner + `brief4you://add` deep-link flow), `RssViews.swift`, `ProjectsView.swift`, `PodcastView.swift`, `VideoPlayerScreen.swift`, `PDFViewerScreen.swift`, `ChatSheet.swift`, `ProfileView.swift` (includes Back Tap / Action Button shortcut guide), `SignInView.swift`, `TimeReclaimedView.swift`, `InsightCardView.swift`.
- `Shared/` — `LinksAPI.swift`, `Models.swift`, `Theme.swift`, `AppGroup.swift` (includes `TextOverrides` ETag cache used by `L(...)` with async-safe `withLock`), `MicroDelightViews.swift` (shared animated violet artisan & spark burst views).
- `ShareExtension/` — `ShareView.swift`, `ShareViewController.swift` (opaque `.systemBackground` sheet), `BrandWordmark.png`.

## 5. API Surface Map

| Area | Key Routes |
|---|---|
| Health / Version / Config | `GET /health`, `GET /api/version`, `GET /api/config`, `GET /api/demo-brief`, `GET /api/events` (SSE live sync) |
| Auth & Profile | `POST /api/auth/session`, `/api/auth/mobile/authorize`, `/api/auth/mobile/token`, `/api/auth/logout`, `GET/PATCH/DELETE /api/me` |
| Library & Analysis | `GET/POST /api/links`, `GET /api/links/lookup?url=`, `GET/PUT/DELETE /api/links/{id}` (optional `?language=`), `POST /api/links/{id}/analyze`, `POST /api/links/{id}/translate`, `/chapters`, `/chat`, `/share`, `GET /api/stats/time-reclaimed` |
| PDFs | `POST /api/documents`, `POST /api/documents/from-url`, `GET /api/links/{id}/document` |
| Feeds & Inbox | `/api/rss-feeds...`, `GET /api/rss-posts...`, `GET/POST /api/messages...` |
| Projects | `/api/projects...` (CRUD with per-project `language`, membership with background translation on cross-language add, `GET /api/projects/{id}/links`, combined summary) |
| Podcasts & Schedule | `/api/podcast-queue...`, `/api/podcasts...`, `GET /api/podcasts/feed/{token}.xml`, `/api/podcast-schedules...` (multi-schedule CRUD + legacy `/api/podcast-schedule`) |
| Admin / Owner | `/api/prompts...`, `/api/admin/dashboard`, `/api/admin/performance` (`GET`, `/probe`, `/reset`), `/api/admin/users`, `/api/admin/rss-policies`, `/api/admin/pricing`, `/api/admin/chat-models`, `/api/admin/texts...`, `/api/admin/languages`, `/api/languages/request` (public anonymous ping), `/api/texts` (public ETag cache), `/api/extension-settings` |

## 6. Deployment & Local Validation

- **Hosting:** Single Render free web service (`render.yaml`) running Uvicorn/FastAPI and serving `web/dist`. Cold starts take ~30–60s after idle sleep.
- **Data & Storage:** Neon PostgreSQL + Neon Auth + private S3-compatible object storage (Cloudflare R2).
- **Key Env Var Groups:** Core (`DATABASE_URL`, `NEON_AUTH_URL`, `ADMIN_EMAILS`, `OWNER_EMAIL`, `MOBILE_REDIRECT_URIS`, `EXTENSION_REDIRECT_URIS`), AI/Transcript/YouTube (`TRANSCRIPT_API_KEY`, `YOUTUBE_DATA_API_KEY` optional, `GEMINI_API_KEY`, `GEMINI_MODEL`, daily limits), PDF limits, Podcast/TTS/Storage (`FISH_API_KEY`, `GEMINI_TTS_MODEL`, `S3_*`, `PODCAST_MONTHLY_BUDGET_USD`).
- **Local builds:**
  - Web: `cd web && npm run build`
  - Extension: `cd web && npm run build:extension` (emits `web/dist-extension`)
  - Backend: `.venv/bin/python -m pytest` (uses mocked providers & SQLite fallback when `DATABASE_URL` is unset)

### Versioning (4 Independent Release Units)
Each deployable surface tracks its own version number (while embedding the Git commit hash for traceability), and each active platform exposes an **About** popup from the user icon menu with the long Brief4you wordmark logo, short pitch, and version/build info:
- **Web App + Backend (Render):** `VERSION` at repo root (read by `backend/app/version.py` and `web/build-info.ts` → `appVersion()`).
- **Chrome Extension (Chrome Web Store):** `web/extension/manifest.json` `"version"` (read by `web/build-info.ts` → `extensionVersion()`).
- **iOS App + Share Extension (App Store):** `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `ios/Brief4you.xcodeproj` (mirrored in `ios/Tests/project.yml`).
- **Android App (Play Store, future):** `versionName` / `versionCode` in `android/app/build.gradle.kts`.
