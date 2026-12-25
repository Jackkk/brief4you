# Brief4you architecture handoff

**Purpose:** portable technical context for continuing Brief4you development in another AI conversation. Treat the checked-out source as authoritative if it has moved beyond the revisions listed below.

**Snapshot checked:** 2026-12-20  
**Production API / web app:** `https://links-app-m5g7.onrender.com`  
**API/web release:** `1.1.0`, source commit `0100482db7bc27c4da4690e8481d9a955bbe43fe` (`Jackkk/links-app`, `main`)  
**iOS release:** `1.2`, build `5`, source commit `9309bef967597d9b22b0e1350b26f4fc57e0e4c1` (`Jackkk/MyTestApp`, `main`)

## 1. Product and system at a glance

Brief4you saves YouTube videos, PDFs, and ordinary web links in a user's library. YouTube videos are transcribed and summarized in the user's profile language; PDFs are extracted and summarized privately for their owner. Users organize items in projects, generate project summaries and create narrated podcasts. The product has three client surfaces:

- **Web app:** React, TypeScript and Vite. The FastAPI service serves its production build.
- **iPhone app and iOS Share Extension:** SwiftUI app; the Share Extension accepts shared URLs and sends them to the same API.
- **Chrome extension:** Manifest V3 side panel, service worker and YouTube content script. Its React UI and API client reuse parts of the web frontend.

All clients use the same HTTPS API. Clients do not connect directly to PostgreSQL, object storage, Gemini, TranscriptAPI or Fish Audio. Google sign-in is provided through Neon Auth; the API issues its own long-lived app token for normal requests.

## 2. System architecture

![Brief4you system architecture](./brief4you-system-architecture.svg)

The SVG above is the rendered diagram for viewers that do not draw Mermaid. The editable Mermaid source follows.

```mermaid
flowchart LR
    Person[User]

    subgraph Clients["Client applications"]
        Web["Web app<br/>React + Vite"]
        IOS["iPhone app<br/>SwiftUI"]
        Share["iOS Share Extension<br/>SwiftUI"]
        Panel["Chrome side panel<br/>React"]
        Worker["Chrome service worker<br/>MV3"]
        YouTubeCS["YouTube content script<br/>button, time and seek"]
        Browser["Chrome tab / PDF picker"]
        Web -->|shares API client and UI pieces| Panel
        Panel <-->|runtime messages| Worker
        YouTubeCS <-->|runtime messages| Worker
        Browser --> YouTubeCS
        IOS <-->|shared Keychain token / App Group| Share
    end

    NeonAuth["Neon Auth<br/>Google sign-in"]
    API["FastAPI service<br/>Render web service<br/>REST API + serves built web UI"]
    DB[("Neon PostgreSQL<br/>users, links, projects,<br/>analyses and jobs")]
    ObjectStore[("Private S3-compatible storage<br/>Cloudflare R2 in production<br/>PDFs and podcast audio")]
    Transcript["TranscriptAPI<br/>YouTube transcript / metadata"]
    Gemini["Google Gemini<br/>video/PDF analysis,<br/>chapter titles and podcast scripts"]
    TTS["Podcast speech providers<br/>Gemini TTS or Fish Audio"]
    YT["YouTube<br/>official embed / oEmbed"]

    Person --> Web
    Person --> IOS
    Person --> Browser
    Web <-->|Google auth / JWT| NeonAuth
    IOS <-->|web auth session / one-time code| API
    Panel <-->|Chrome identity / one-time code| API
    Share -->|HTTPS JSON, Bearer app token| API
    Web -->|HTTPS JSON, Bearer app token| API
    IOS -->|HTTPS JSON, Bearer app token| API
    Panel -->|HTTPS JSON or PDF bytes, Bearer app token| API
    Worker -->|HTTPS API requests| API
    API <--> DB
    API <--> ObjectStore
    API --> Transcript
    API --> Gemini
    API --> TTS
    Web -->|official player| YT
    IOS -->|official player| YT
    YouTubeCS -->|seek current tab video| YT
```

### Trust and storage boundaries

- **Neon PostgreSQL** is the system of record for users, per-user library links, projects, prompts, analysis metadata/results, transcripts, chapters, podcast queue/job state, and usage/budget records.
- **Private object storage** holds original PDF files and generated podcast audio/chunks. The database stores object keys and metadata, not public file URLs. Production uses S3-compatible Cloudflare R2 settings.
- **Video analysis is shared** by YouTube video ID, language and prompt set. A user's saved `Link` remains their own library record.
- **PDFs are private per user.** Their original file and analysis are not deduplicated or shared with other users.
- **Video playback** uses the official YouTube embedded player or opens YouTube; the application does not download video streams. A browser content script can seek the currently open YouTube video.
- Provider keys and database/storage credentials belong in Render environment variables. Never copy secrets from local configuration or commit them.

## 3. Important workflows

### YouTube save, analysis and chapters

![YouTube analysis and chapters flow](./brief4you-video-analysis-flow.svg)

```mermaid
sequenceDiagram
    actor User
    participant Client as Web iPhone Chrome
    participant API as FastAPI
    participant DB as Neon PostgreSQL
    participant TA as TranscriptAPI
    participant AI as Gemini

    User->>Client: Save or share YouTube URL
    Client->>API: Save a YouTube link
    API->>DB: Create or find the user's link
    API->>DB: Check cache by video ID language and prompt set
    alt Shared analysis already exists
        DB-->>API: Cached analysis
    else New analysis required
        API->>TA: Fetch transcript and metadata
        TA-->>API: Transcript with timestamps and metadata
        API->>DB: Cache transcript and metadata
        API->>AI: Generate analysis in profile language
        AI-->>API: Summary, insights, conclusion and enabled prompt sections
        API->>DB: Save shared analysis
    end
    API-->>Client: Link and analysis response
    opt Chapters not already prepared
        API->>DB: Mark chapters pending and schedule background work
        API->>TA: Read creator chapters from video description
        alt Creator chapters available
            API->>AI: Translate creator titles when needed
        else No valid creator chapters
            API->>TA: Ensure timestamped transcript is available
            API->>AI: Propose chapters in profile language
        end
        API->>DB: Validate and cache chapters by video ID and language
    end
    Client->>API: Read chapters for saved link
    API-->>Client: Return done pending unavailable or error
```

Behavior to preserve:

- `POST /api/links` creates or reuses the user's library entry. YouTube URL variants are canonicalized to the video ID for duplicate matching.
- A cached analysis is reused for the same video, language and standard prompt set. Otherwise TranscriptAPI supplies transcript text and Gemini generates the enabled sections.
- Chapters are prepared after a new analysis response, not in the synchronous response path. The client may briefly see `pending`; it should poll the read-only GET endpoint. Older items can still use the lazy chapter-generation endpoint.
- Chapters use creator timestamps when valid. If there are no creator chapters, Gemini may propose chapters only from actual transcript timestamps; the server validates timing. Unavailable chapters should not be invented.
- New analyses and paid chapter runs have independent per-user daily limits; defaults are 20/day, admins are exempt. Cached results do not incur a new analysis/chapter run.
- Thumbnail and video metadata are shared by video ID. Missing thumbnails/embeddability may be filled through YouTube oEmbed in a background task.

### PDF import and analysis

1. The user uploads a local PDF, imports a public PDF URL, or confirms a browser-authenticated PDF upload.
2. FastAPI checks the size and PDF signature, extracts text, and stores the original in private object storage. The database records a per-user `Link` and `Document`.
3. If the PDF has a usable text layer, extracted text is sent to Gemini. If it is scanned or partly scanned and within configured page/size limits, the server can send the PDF pages to Gemini for visual reading.
4. The resulting analysis is private to the PDF owner. It uses that user's language and the enabled prompts. The same PDF can be placed in projects and used as podcast source material.
5. The PDF viewer fetches the original through `GET /api/links/{id}/document` with the user's Bearer token; byte ranges are supported.

Chrome's built-in PDF viewer is not scriptable. The extension can identify a PDF URL and display its analysis, but cannot control the built-in viewer's pages. For a login-protected PDF, the extension asks before downloading with browser cookies and uploading the bytes. This sends that document to Brief4you storage and Gemini processing.

### Podcast creation

1. The client selects items, optionally from the per-user cross-project podcast queue.
2. `POST /api/podcasts/estimate` gives an estimate; `POST /api/podcasts` validates ownership/configuration and enqueues a job.
3. A background worker in the web service creates a script with Gemini, synthesizes audio with Gemini TTS or Fish Audio, saves audio chunks and assembles an MP3 in private object storage.
4. Progress, stage, chunk completion, cost estimates and retry state are persisted in PostgreSQL. Clients poll the podcast endpoint. Audio is returned through a short-lived signed URL.
5. The queue is a convenience selection list; podcast items may be selected across projects. Items used in a podcast are removed from the queue.

The worker runs in the FastAPI process rather than a separate paid worker. A Render restart can interrupt an in-flight job; completed chunks are retained, and a user retry resumes without re-requesting completed chunks. Uncertain paid calls require explicit user confirmation before retry.

## 4. Data model and ownership

![Brief4you data ownership model](./brief4you-data-model.svg)

```mermaid
flowchart TB
    User["User<br/>Neon Auth identity"]
    Token["ApiToken<br/>SHA-256 token hash"]
    Link["Link<br/>user library entry"]
    Project["Project<br/>user-owned"]
    Membership["ProjectLink<br/>many-to-many"]
    Analysis["VideoAnalysis<br/>shared by video + language + prompt set"]
    Transcript["VideoTranscript<br/>shared by video ID"]
    Meta["VideoMeta<br/>thumbnail, duration, creator chapters"]
    Chapters["VideoChapters<br/>shared by video ID + language"]
    Document["Document<br/>owner-only PDF metadata/text"]
    Queue["PodcastQueueItem<br/>user + link"]
    Podcast["Podcast<br/>user job, source snapshot and state"]
    Chunk["PodcastChunk<br/>generated audio chunk"]
    Storage["Private object storage<br/>PDF/audio objects"]

    User --> Token
    User --> Link
    User --> Project
    Link --> Membership
    Project --> Membership
    Link -. video_id + language .-> Analysis
    Link -. video_id .-> Transcript
    Link -. video_id .-> Meta
    Link -. video_id + language .-> Chapters
    Link -->|PDF only| Document
    User --> Queue
    Link --> Queue
    User --> Podcast
    Podcast --> Chunk
    Document -->|storage key| Storage
    Chunk -->|storage key| Storage
```

The dotted video relationships represent shared cache keys, not library ownership. Removing a user's video link removes that library entry, not the shared video analysis/transcript/metadata. Removing a PDF link also schedules deletion of its private object. Project membership never changes who owns the link.

## 5. Client architecture and source map

### Web app and Chrome extension (`Jackkk/links-app`)

- `backend/app/main.py`: FastAPI app, lifecycle, CORS, health/version endpoints, routers, static web app serving.
- `backend/app/routes.py`: profiles, links, projects, prompts, and routes related to video analysis.
- `backend/app/auth.py`, `auth_routes.py`: Neon JWT verification, app token issue/revoke, current-user/admin checks, web/mobile/extension auth.
- `backend/app/analysis.py`, `transcript.py`, `gemini.py`: transcript caching and video analysis.
- `backend/app/chapters.py`, `player_routes.py`, `video_meta.py`: chapters, player metadata and display/player endpoints.
- `backend/app/document_routes.py`, `documents.py`, `pdf_extract.py`, `safe_fetch.py`: PDF upload/import, extraction, analysis and private download.
- `backend/app/podcast_routes.py`, `podcast_queue.py`, `podcast_worker.py`, `podcast_script.py`, `tts.py`, `storage.py`, `budget.py`: podcast APIs, queue, worker, speech, storage and budget.
- `backend/app/models.py`, `schemas.py`, `migrations.py`, `database.py`: SQLAlchemy models, API schemas, startup migration helpers and DB connection.
- `frontend/src/App.tsx`: web app composition and navigation.
- `frontend/src/api.ts`, `types.ts`: shared typed API client/contracts. The extension configures this same API client with its own token storage.
- `frontend/src/auth.ts`, `i18n.tsx`: web sign-in and English/French strings.
- `frontend/src/components/`: reusable web UI, including media, projects, podcasts, profile and version components.
- `frontend/extension/manifest.json`: MV3 permissions, panel, background service worker and YouTube content script registration.
- `frontend/extension/src/SidePanel.tsx`, `ItemView.tsx`: extension panel and active tab/item view.
- `frontend/extension/src/background.ts`: service worker, context menu, save notifications, badges and side-panel opening.
- `frontend/extension/src/auth.ts`, `session.ts`: extension PKCE sign-in, session state and messaging helpers.
- `frontend/extension/src/youtube.ts`: YouTube SPA watch-page button, current-time lookup and seek messaging.
- `frontend/extension/`: `npm run build:extension` emits the unpacked extension to `frontend/dist-extension`.

The extension's toolbar click opens the side panel (there is no separate popup). It follows the active tab, can auto-save a video/PDF, provides project and podcast queue controls, imports a local PDF, lists recent items and supports right-click saving. It relies on Chrome MV3 permissions and fixed extension identity for the auth callback. If the signing key/manifest key or extension ID changes, update the backend redirect URI as well.

### iPhone app and Share Extension (`Jackkk/MyTestApp`)

- `MyTestApp/MyTestApp/MyTestAppApp.swift`: SwiftUI entry point.
- `Views/RootView.swift`, `AppModel.swift`: sign-in state, profile/language, app-level feature models and navigation state.
- `Shared/LinksAPI.swift`, `Models.swift`: typed REST client and API models.
- `Shared/AppGroup.swift`: shared App Group settings and Keychain token access so the Share Extension can use the signed-in session.
- `ShareExtension/ShareViewController.swift`, `ShareView.swift`: receives iOS share-sheet items, extracts a URL and calls the API.
- `Views/LibraryView.swift`, `VideoPlayerScreen.swift`, `PDFViewerScreen.swift`, `ProjectsView.swift`, `PodcastView.swift`: primary product screens.
- `Tests/`: unit, UI, mock-backend and optional real-backend tests. The full Xcode UI suite is comparatively slow; prefer the documented targeted test selector for changes.

iOS sign-in opens the server's `/mobile-login` in `ASWebAuthenticationSession`, uses a one-time authorization code with PKCE S256, exchanges it for an app token, and stores that token in the shared Keychain access group.

## 6. API surface map

Protected API calls use `Authorization: Bearer <app-token>` unless marked public. Errors generally include a human-readable `detail` and may include a machine-readable `code`.

| Area | Main routes / behavior |
|---|---|
| Health and version | `GET /health`, `GET /api/version` — public; health is also the Render wake-up check. |
| Configuration and auth | `GET /api/config`, `POST /api/auth/session`, `/api/auth/mobile/authorize`, `/api/auth/mobile/token`, `POST /api/auth/logout`; web uses Neon JWT exchange, iOS/Chrome use one-time code + PKCE via `/mobile-login`. |
| User profile | `GET/PATCH /api/me`, `DELETE /api/me` — profile language, admin state, usage limits, `auto_analyze_on_capture` flag, and permanent account deletion (Apple Guideline 5.1.1(v); preserves shared video caches). |
| Library | `GET/POST /api/links`, `GET /api/links/lookup?url=`, `GET/PUT/DELETE /api/links/{id}`, `POST /api/links/{id}/analyze`, project assignment, transcript retrieval. |
| Projects | `/api/projects...` — CRUD, project links and combined summary. |
| Prompts/admin | `/api/prompts...`, podcast/chapter prompt settings, display settings and extension text settings; writes are admin-only where applicable. |
| Chapters and playback | `/api/links/{id}/chapters` (read) and chapter generation endpoint for old/retry cases; player metadata, transcript and YouTube thumbnail/embed information. |
| PDFs | `POST /api/documents` accepts raw PDF bytes; `POST /api/documents/from-url` imports a public URL; `GET /api/links/{id}/document` streams the owner's PDF with range support. |
| Podcast queue | `GET/POST/DELETE /api/podcast-queue...`; queue is per user and may span projects. |
| Podcasts | `/api/podcasts/options`, `/estimate`, create/list/get/retry/delete and `/audio-url`; audio URLs are short-lived. |
| Chrome extension settings | `GET /api/extension-settings`; admins `PUT/DELETE` configurable English/French post-podcast text and link label. |

For exact request/response shapes, inspect `backend/app/schemas.py`, route modules and the current frontend `types.ts` / `api.ts`. The API contract is source-compatible across web, extension and iOS; coordinate any breaking contract change across all three clients.

## 7. Deployment, configuration and operations

### Production topology

- One Render **free web service** named `links-app` runs Uvicorn/FastAPI and serves the built Vite site from `frontend/dist`.
- `render.yaml` defines build: install Python requirements, `npm ci` in `frontend`, build frontend; start: `uvicorn app.main:app --app-dir backend --host 0.0.0.0 --port $PORT`.
- Render health check: `/health`; auto-deploy is enabled from `main`.
- Neon provides managed PostgreSQL and Neon Auth. The FastAPI startup creates missing tables, runs small additive compatibility migrations, recovers queued/interrupted podcast work, and starts the in-process podcast worker.
- Render free-tier sleep can cause a cold start (historically around 30–60 seconds). The UI should show waiting/loading state. Do not interpret cold start as provider/API failure.

### Environment variable groups

Set values in Render's environment settings, never in the architecture document or source:

- **Core:** `DATABASE_URL`, `NEON_AUTH_URL`, `ADMIN_EMAILS`, `LEGACY_OWNER_EMAIL`, `MOBILE_REDIRECT_URIS`, `EXTENSION_REDIRECT_URIS`.
- **Video analysis:** `TRANSCRIPT_API_KEY`, `GEMINI_API_KEY`, `GEMINI_MODEL`, `DAILY_ANALYSIS_LIMIT`, `DAILY_CHAPTER_LIMIT`.
- **PDF limits:** `PDF_MAX_MB`, `PDF_MAX_PAGES`, `PDF_SCAN_MAX_PAGES`, `PDF_SCAN_MAX_MB`.
- **Podcast providers/storage/budget:** `FISH_API_KEY`, `GEMINI_TTS_MODEL`, optional voice/model settings, `S3_ENDPOINT_URL`, `S3_BUCKET`, `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY`, `PODCAST_MONTHLY_BUDGET_USD`, and worker/queue limit settings.

The extension auth redirect is tied to the public key in `frontend/extension/manifest.json`. Production `/api/config` was checked after deployment and includes the callback for the current extension ID.

### Local development and validation

- Backend: follow `README.md`; use a local Python environment and local SQLite fallback when `DATABASE_URL` is unset. Provider calls should be mocked for tests unless explicitly approved.
- Web: `cd frontend && npm ci && npm run dev`; same-origin API by default. `VITE_API_BASE_URL` can override the API base.
- Extension: `cd frontend && npm ci && npm run build:extension`; load `frontend/dist-extension` from `chrome://extensions` with Developer mode enabled. `VITE_EXTENSION_BACKEND` can point at a local backend during build.
- iOS: open the Xcode project generated/managed by the repository setup and build the app target. A code change requires rebuilding/reinstalling to appear on-device.
- Tests: backend uses pytest and has mocked provider tests; frontend/extension TypeScript checks and Vite builds are separate; iOS has unit and UI tests plus an optional real-backend test target. Use focused tests rather than the long full UI suite.

## 8. Current verification, limitations and follow-up

### Verified in the current project history

- Backend/web/extension release `1.1.0` was pushed to `Jackkk/links-app` and deployed successfully to Render at commit `0100482db7bc27c4da4690e8481d9a955bbe43fe`.
- `/api/version` was checked against that deployed SHA; `/api/config` includes the current Chrome auth callback.
- Backend pytest: 223 passed with provider calls mocked. Python lint and TypeScript checks passed; web and extension builds passed.
- Extension UI behavior was exercised with a stubbed Chrome API and fake backend, including signed-out EN/FR, auto-save feedback, chapter seeking, podcast queue/create, PDF import and recent items.
- iOS Brief4you icon and display-name release `1.2` build `5` was built once without warnings and pushed to `Jackkk/MyTestApp` at commit `9309bef967597d9b22b0e1350b26f4fc57e0e4c1`.

### Still needs real-world verification

- Load the unpacked extension in real Chrome and verify Google sign-in / `launchWebAuthFlow`, context-menu notifications/badge, injected YouTube button and seek behavior, and protected-PDF confirmation/fetch/upload.
- Real TranscriptAPI/Gemini analysis and chapter generation have not been comprehensively verified with paid providers. The design has mocked coverage, not an end-to-end live provider guarantee.
- Verify real R2 PDF upload/download and scanned-PDF Gemini processing. Production S3/R2 credentials and end-to-end behavior are not established by the code review alone.
- The supplied logo source was only 136×128 pixels when the app icon was made; the 1024px app icon is upscaled and may look soft at full size. A vector or high-resolution source would improve it.

### Security & App Store readiness

- **Legacy `X-API-Key` fallback is disabled** in `backend/app/auth.py`; all protected endpoints require a valid Bearer app token (`lk_...`) or Neon JWT. Remove/rotate any old `API_KEY` value in Render environment variables.
- **In-app account deletion (`DELETE /api/me`)** is implemented across backend, Web `ProfilePage`, and iOS `ProfileView`.
- **Sign in with Apple (Guideline 4.8)** still requires enabling the capability in Apple Developer Portal / Xcode Signing & Capabilities and Neon Auth before wiring the UI button.
- Browser-cookie PDF upload remains gated by explicit per-file confirmation.

Other cautions:

- App tokens are long-lived (one year); the backend stores only their SHA-256 hashes and supports logout/revocation. Web token storage uses browser local storage; iOS uses Keychain; Chrome uses `chrome.storage.local`.
- The current backend CORS middleware allows all origins. Review before exposing additional sensitive APIs or broadening deployment.
- Auto-saving a previously unseen video/PDF can cause paid provider work. Keep UI cost/limit behavior clear and use mocked providers for routine tests.
- No commit or deployment is implied by this handoff. Do not push, deploy, invoke paid providers, alter production settings, or perform destructive migrations without the user's explicit approval.

## 9. Suggested starting prompt for a new AI conversation

> Continue development of Brief4you using the attached architecture handoff as context. First inspect the current checked-out source and compare it with the handoff's recorded revisions; source code and current deployed contracts take precedence if they differ. The app spans `Jackkk/links-app` (FastAPI, React web app and Chrome MV3 extension) and `Jackkk/MyTestApp` (SwiftUI iOS app and Share Extension). Keep API changes compatible across web, Chrome and iOS. Never copy secrets into messages or files. Use mocked providers for normal tests; ask before any paid provider calls, production changes, push/deploy, or destructive database operation. The documented legacy iOS API-key fallback is a security concern that should be removed/rotated before wider distribution.

---

## 10. Updates Added on 2026-12-22 (`462d0b3` – `bf61e7b`)

- **Web UI & Landing Page:** New landing page in `frontend/src/components/SignIn.tsx` + `landing.css` (using `/logo.svg`), downloadable Chrome extension zip at `/downloads/brief4you-chrome-extension.zip` with Developer Mode install steps, silent `/health` wake-up ping, and cached real demo brief (`GET /api/demo-brief`).
- **Signed-in App:** Sticky top bar with user avatar menu (Profile, EN/FR, Admin, Sign out), icon-only Refresh button with tooltip, sticky library toolbar (`+ Add source`, `Select`, view switcher, search & filter chips), unified `+ Add source` modal with inline project creation, centered Video/PDF overlay modal, List-mode source icons, Gallery summary modal, and refined visual styling.
- **Roles & Admin Area (`backend/app/admin_routes.py`, `admin_settings.py`, `usage.py`, `AdminPage.tsx`):** `owner` / `admin` / `user` roles (`OWNER_EMAIL` pinned), `usage_events` metering across Gemini/TranscriptAPI/Fish, live monthly/yearly R2/S3 storage cost estimate, owner toggle for admin cost visibility, and editable unit pricing.
- **Phase 1 Features:**
  - Web article extraction (`backend/app/article.py`, SSRF-safe via `safe_fetch` rules; `web_articles` / `web_analyses`).
  - Unlisted shareable brief pages (`/s/<slug>`, `backend/app/share_routes.py`, `SharedBriefPage.tsx`, video/web only) + Copy Markdown (`Copy MD`).
  - Private Podcast RSS feed (`backend/app/rss_routes.py`, `GET /api/podcasts/feed/{token}.xml`, Apple Podcasts & CarPlay compatible, revocable/rotatable via `rss_token:<user_id>`).

---

## 11. v1.3.0 — RSS Reader, "From my RSS", In-App Timezone Podcast Scheduler & User Inbox

- **RSS & YouTube Channel Auto-Discovery** (`backend/app/feed_discovery.py`): SSRF-safe RSS 2.0, Atom, HTML `<link rel="alternate">`, path probing, and YouTube `@handle` / `/channel/UC...` channel feed discovery.
- **"Only New Posts" Feed Engine & `"From my RSS"` Stream** (`backend/app/feed_service.py`, `feed_routes.py`, Web `RssStreamPage.tsx` / `RssComponents.tsx`, Chrome Extension `SidePanel.tsx`, iOS `RssViews.swift` / `ShareView.swift`):
  - Feed CRUD + `i` info modal (7-day items/day bar chart + main website link) in both Catalog and Projects.
  - Clicking a feed opens its collected post headers & reader overlay; `"From my RSS"` provides a unified chronological feed across all subscribed sources with reader overlay + on-demand Gemini summaries.
  - iOS Share Extension & Chrome Extension detect YouTube channels and subscribe them directly to projects.
- **In-App Local-Timezone Podcast Scheduler & Overflow Prioritization** (`backend/app/scheduler.py`, Web `PodcastScheduleCard.tsx`, iOS `PodcastScheduleCardView`):
  - 60-second FastAPI background loop evaluating schedules in each user's local IANA timezone (`zoneinfo.ZoneInfo`).
  - Supports **Global** vs **Per-Project** episodes and **Same every day** vs **Per-day-of-week** project selection.
  - Eliminates short posts (`< min_post_words`), uses Gemini on post headers + feed priority weights + user's custom `priority_prompt` when volume exceeds `max_posts_per_episode`, and posts an unread notification to `user_messages` (lighting up the red unread badge on the user avatar menu -> **Messages**).
- **Admin Plan Policies** (`AdminPage.tsx` -> `RSS & plans`, `/api/admin/rss-policies`): Per-plan (`free`, `admin`, `owner`) control over **Eager AI summarization** (starts off / on-demand), **Post retention period** (days or **Infinite**), **Scheduled Auto-Podcasts**, and **Auto-analyze on capture** (`auto_analyze_capture_plans`, exposed as `auto_analyze_on_capture` on `/api/me` for Chrome & iOS Share Extension).

---

## 12. Design System & Current UI State

- **Single source of truth:** [`DESIGN.md`](./DESIGN.md), [`design-tokens.json`](./design-tokens.json), and [`COMPONENT_CATALOGUE.md`](./COMPONENT_CATALOGUE.md) — **Direction 04 (*The Brief Ribbon*)**, **Logo B**, light & dark themes, and **dark-violet audio reader cards** (`#2E0C7A → #4314A3 → #1B0649`).
- **Unified navigation & wording:** **`Library · Feeds · Projects · Podcasts`** on Web and iOS; neutral **`Private Podcast Feed`** copy (*"Listen in your favorite podcast app."* — no proprietary wording like CarPlay); plain-language **`+ Add to podcast` / `In podcast (n)`** labels.
- **Web & Chrome UX:** Top-bar **Notifications Bell**, `Admin` tucked inside avatar menu, `Podcasts` split into 3 sub-tabs (**`Episodes · Create · Schedule`**), no silent auto-download on completion, instant accessible `[data-tip]` tooltips across buttons, in-app Delete `ConfirmDialog`, Chrome single-CTA webpage card with collapsed `More options`, and freshly packaged `frontend/public/downloads/brief4you-chrome-extension.zip` + Logo B favicon (`/favicon.png?v=b`).
- **iPhone App UX:** Native bottom tab bar (`Library · Feeds · Projects · Podcasts`) with `PlayerBar` docked above it, dark-violet `Private Podcast Feed` card, in-app **Delete account** dialog, `autoAnalyzeOnCapture` decoded on `Me`, and raw `debugSection` removed from Share Extension.
