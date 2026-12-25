# Brief4you — Database Architecture & Schema

**Source of truth:** `links-app/backend/app/models.py` (SQLAlchemy ORM)  
**Production engine:** Neon PostgreSQL (`DATABASE_URL`)  
**Local fallback:** SQLite (`backend/links.db`)  
**Binary files:** Private S3-compatible object storage (Cloudflare R2 in production) — only object keys and metadata are stored in the database.

---

## 1. High-level Architecture

Brief4you uses **21 tables** divided into five logical domains:

1. **Identity & Auth** (`users`, `api_tokens`, `mobile_auth_codes`)
2. **Private Library & Projects** (`links`, `documents`, `projects`, `project_links`, `project_summaries`)
3. **Shared YouTube Cache** (`video_analyses`, `video_transcripts`, `video_meta`, `video_chapters`)
4. **Podcasts & Budget** (`podcast_queue_items`, `podcasts`, `podcast_chunks`, `podcast_budget_months`)
5. **Prompts, Quotas & Ops** (`prompts`, `analysis_runs`, `chapter_runs`, `podcast_runs`, `app_meta`, `storage_orphans`)

### Core Ownership Rules
- **User-private:** `links`, `documents` (PDF bytes + analysis), `projects`, `project_summaries`, `podcast_queue_items`, `podcasts`, `podcast_chunks`. Nothing here is deduplicated or shared across users.
- **Globally shared (cached by `video_id`):** `video_transcripts`, `video_meta`, `video_analyses` (keyed by `video_id + language + prompt_set`), and `video_chapters` (keyed by `video_id + language`). Saving the same YouTube video twice reuses paid API outputs.
- **Money representation:** All podcast costs and budgets are stored as integer **micro-dollars** (`1 USD = 1_000_000`) to avoid floating-point rounding drift.

---

## 2. Entity-Relationship Diagram

Solid lines (`||--o{`) represent enforced SQL foreign keys. Dotted lines (`}o..o|`) represent **logical shared-cache lookups** (no FK constraint, so deleting a user's link never deletes shared video data).

```mermaid
erDiagram
    users ||--o{ api_tokens : "has (CASCADE)"
    users ||--o{ mobile_auth_codes : "has (CASCADE)"
    users ||--o{ projects : "owns (CASCADE)"
    users ||--o{ podcast_queue_items : "queues (CASCADE)"
    users ||--o{ podcasts : "owns (CASCADE)"
    users ||--o{ links : "owns (logical user_id)"

    links ||--o| documents : "PDF only (CASCADE)"
    links ||--o{ project_links : "in (CASCADE)"
    projects ||--o{ project_links : "contains (CASCADE)"
    projects ||--o{ project_summaries : "has (CASCADE)"
    links ||--o{ podcast_queue_items : "queued (CASCADE)"

    projects |o--o{ podcasts : "source (SET NULL)"
    podcasts ||--o{ podcast_chunks : "splits into (CASCADE)"

    links }o..o| video_analyses : "video_id + language + prompt_set"
    links }o..o| video_transcripts : "video_id"
    links }o..o| video_meta : "video_id"
    links }o..o| video_chapters : "video_id + language"

    users {
        varchar id PK "Neon Auth user ID"
        varchar email "indexed"
        bool email_verified
        varchar name
        text image
        varchar language "en | fr"
        timestamptz created_at
    }

    api_tokens {
        int id PK
        varchar user_id FK
        varchar token_hash UK "SHA-256 only"
        varchar kind "web | mobile"
        timestamptz last_used_at
        timestamptz expires_at "365 days"
    }

    mobile_auth_codes {
        int id PK
        varchar code_hash UK "SHA-256 only"
        varchar user_id FK
        varchar code_challenge "PKCE S256"
        varchar redirect_uri
        timestamptz expires_at "5 min"
        timestamptz used_at
    }

    links {
        int id PK
        varchar user_id "nullable legacy"
        text url
        varchar title
        varchar video_id "YouTube ID, indexed"
        varchar language "en | fr"
        varchar kind "pdf | null"
        timestamptz created_at
        timestamptz updated_at
    }

    documents {
        int id PK
        int link_id FK "unique"
        varchar user_id "indexed"
        varchar filename
        text source_url "null if uploaded"
        varchar storage_key "R2/S3 key"
        bigint size_bytes
        varchar sha256 "per-user dedup"
        int page_count
        int pages_read
        int pages_without_text
        text text "deferred"
        int text_chars
        bool text_truncated
        varchar analysis_status "none | done | error"
        varchar analysis_mode "text | pages"
        json analysis_sections
    }

    projects {
        int id PK
        varchar user_id FK
        varchar name
        timestamptz created_at
        timestamptz updated_at
    }

    project_links {
        int id PK
        int project_id FK "UK(project, link)"
        int link_id FK
        timestamptz created_at
    }

    project_summaries {
        int id PK
        int project_id FK "UK(project, lang)"
        varchar language
        varchar status "done | error"
        varchar model
        text content
        int link_count
        varchar fingerprint "input hash"
    }

    video_analyses {
        int id PK
        varchar video_id "UK triple"
        varchar language "UK triple"
        varchar prompt_set "UK triple (standard)"
        varchar status "done | error"
        varchar model
        json sections
        timestamptz generated_at
    }

    video_transcripts {
        int id PK
        varchar video_id UK
        text text
        varchar language
        varchar video_title
        json segments "deferred timestamps"
        int length_seconds
        timestamptz fetched_at
    }

    video_meta {
        int id PK
        varchar video_id UK
        varchar thumbnail_url
        varchar author_name
        int length_seconds
        bool embeddable
        json creator_chapters
        timestamptz oembed_checked_at
        timestamptz description_checked_at
    }

    video_chapters {
        int id PK
        varchar video_id "UK pair"
        varchar language "UK pair"
        varchar status "none|pending|done|unavailable|error"
        varchar source "creator | ai"
        json chapters
        varchar model
        varchar error_code
    }

    podcast_queue_items {
        int id PK
        varchar user_id FK "UK(user, link)"
        int link_id FK
        timestamptz added_at
    }

    podcasts {
        int id PK
        varchar user_id FK
        int project_id FK "SET NULL"
        varchar title
        varchar provider "google | fish"
        varchar model
        varchar script_model
        varchar style "narrator | two_hosts"
        int duration_minutes
        varchar language
        varchar status "queued|running|done|error"
        varchar stage "queued|script|audio|assembling|done"
        int completed_chunks
        int total_chunks
        json sources "snapshot"
        json script
        varchar audio_key "R2/S3 MP3 key"
        bigint reserved_micros
        bigint charged_micros
        bigint in_flight_micros
        bool uncertain
    }

    podcast_chunks {
        int id PK
        int podcast_id FK "UK(podcast, index)"
        int index
        varchar key "R2/S3 chunk key"
        bigint size
        float seconds
    }

    podcast_budget_months {
        varchar month PK "YYYY-MM UTC"
        bigint reserved_micros
        bigint spent_micros
    }

    prompts {
        int id PK
        varchar title
        text instruction
        int position
        bool enabled
    }

    analysis_runs {
        int id PK
        varchar user_id "indexed"
        varchar video_id
        varchar language
        timestamptz created_at
    }

    chapter_runs {
        int id PK
        varchar user_id "indexed"
        varchar video_id
        timestamptz created_at
    }

    podcast_runs {
        int id PK
        varchar user_id "indexed"
        timestamptz created_at
    }

    app_meta {
        varchar key PK
        text value
    }

    storage_orphans {
        int id PK
        varchar prefix "R2/S3 prefix"
        timestamptz created_at
    }
```

---

## 3. Domain & Table Reference

### 3.1 Identity & Authentication

| Table | Purpose | Key Details |
|---|---|---|
| `users` | Authenticated Google users synced from Neon Auth. | `id` is the Neon Auth user ID (string, not auto-int). Stores `email` (indexed), `email_verified`, `name`, `image`, and UI/analysis `language` (`en` or `fr`). |
| `api_tokens` | Long-lived bearer app tokens (`lk_…`, 365 days). | Stores **only** `token_hash` (unique SHA-256). Supports revocation on logout (`DELETE`). `kind` is `"web"` or `"mobile"` (Chrome extension currently also uses `"mobile"`). `last_used_at` updates at most hourly. |
| `mobile_auth_codes` | Short-lived one-time PKCE exchange codes (5 min) for iOS and Chrome extension login. | Stores `code_hash` (unique SHA-256), `code_challenge`, `redirect_uri`, `expires_at`, and `used_at` (atomic single-use guard). |

### 3.2 Private Library & Projects

| Table | Purpose | Key Details |
|---|---|---|
| `links` | Core library entry per user (YouTube video, web link, or PDF). | `user_id` is nullable only for pre-auth legacy rows claimed by `LEGACY_OWNER_EMAIL`. A SQLAlchemy validator automatically extracts `video_id` from `url` when `kind != "pdf"`. `source_type` derives `"pdf"`, `"youtube"`, or `"web"`. |
| `documents` | Private metadata, extracted text, and AI analysis for an imported PDF (`1:1` with `links`). | Unique `link_id` (`ON DELETE CASCADE`). `sha256` enables **per-user** duplicate detection only (never cross-user). `text` is **deferred** so large PDF bodies aren't loaded during library listing. `analysis_mode` records `"text"` (extracted text) vs. `"pages"` (visual PDF reading for scans). |
| `projects` | User-owned folders grouping library items. | Items can belong to multiple projects. Deleting a project cascades only to `project_links` and `project_summaries`, never to `links`. |
| `project_links` | Many-to-many join between `projects` and `links`. | Unique `(project_id, link_id)`. |
| `project_summaries` | Combined on-demand AI synthesis of a project in one language. | Unique `(project_id, language)`. Stores `fingerprint` (hash of included items + analysis versions + language) so the UI knows when a summary is outdated. Keeps the last good result if a retry fails. |

### 3.3 Shared YouTube Cache (No Ownership FK)

All four tables below are keyed by YouTube `video_id` (and `language` where relevant). Deleting a user's `links` row never deletes these cached rows.

| Table | Purpose | Key Details |
|---|---|---|
| `video_analyses` | Shared AI analysis of a YouTube video. | Unique `(video_id, language, prompt_set)` where `prompt_set` is currently `"standard"`. Stores `sections` JSON (`[{prompt_id, title, content}]`) and `model`. Keeps previous good result if a re-run errors. |
| `video_transcripts` | Cached TranscriptAPI transcript (never paid twice). | Unique `video_id`. `segments` (timestamped captions JSON) is **deferred** because it can be large; legacy transcripts without segments fetch them lazily when chapters need them. |
| `video_meta` | Shared public video metadata. | Unique `video_id`. Stores `thumbnail_url` (`i.ytimg.com` only), `author_name`, `length_seconds`, `embeddable` (from YouTube oEmbed), and `creator_chapters` parsed from the description. |
| `video_chapters` | Shared video chapters per language. | Unique `(video_id, language)`. `status`: `none`, `pending`, `done`, `unavailable`, or `error`. `source`: `"creator"` (preferred) or `"ai"` (generated from real transcript timestamps). |

### 3.4 Podcasts & Cost Control

| Table | Purpose | Key Details |
|---|---|---|
| `podcast_queue_items` | Per-user cross-project selection list for the next podcast. | Unique `(user_id, link_id)`. Pre-selected on the Podcast page and cleared when a podcast job is created (items remain in the library). |
| `podcasts` | Durable background job + metadata for one generated episode. | Lifecycle: `queued → running → done \| error` (`stage`: `queued`, `script`, `audio`, `assembling`, `done`). Keeps `sources` snapshot even if source links are deleted. Clears `source_material` once `script` is written. Tracks worker ownership (`run_token`, `heartbeat_at`) and billing safety (`reserved_micros`, `charged_micros`, `usage_micros`, `in_flight_micros`, `uncertain`). |
| `podcast_chunks` | Completed audio segments stored in R2/S3 before MP3 assembly. | Unique `(podcast_id, index)`. Retained on interruption so retrying resumes without re-paying for completed chunks. |
| `podcast_budget_months` | Shared global monthly spending ledger (UTC `YYYY-MM`). | Holds both active `reserved_micros` and finalized `spent_micros` across all users to enforce `PODCAST_MONTHLY_BUDGET_USD`. |

### 3.5 Prompts, Rate Limits & Operations

| Table | Purpose | Key Details |
|---|---|---|
| `prompts` | Global AI questions asked per video/PDF (editable by admins). | Ordered by `position`, toggled via `enabled`. Seeded on first start with `Summary`, `Main insights`, and `Conclusion`. |
| `analysis_runs` | Per-user ledger of new (non-cached) analyses. | Used to enforce `DAILY_ANALYSIS_LIMIT` (default `20/day`, admins exempt). |
| `chapter_runs` | Per-user ledger of paid chapter generations. | Used to enforce `DAILY_CHAPTER_LIMIT` (default `20/day`, admins exempt). |
| `podcast_runs` | Per-user ledger of created podcasts. | Kept even if the podcast is deleted; enforces optional `PODCAST_DAILY_LIMIT`. |
| `app_meta` | Simple key/value store for one-time startup migrations & settings. | Stores migration flags, podcast URL signing secret, and admin-configured settings. |
| `storage_orphans` | Retry queue for R2/S3 prefixes whose deletion failed. | Prevents orphaned PDF or podcast files from accumulating silently in object storage. |

---

## 4. Delete & Cascade Behavior

| Action | Database Effect | Object Storage Effect |
|---|---|---|
| **Delete a `Link` (video)** | Deletes `links` row + cascades `project_links`, `podcast_queue_items`. **Keeps** `video_analyses`, `video_transcripts`, `video_meta`, `video_chapters`. | None. |
| **Delete a `Link` (PDF)** | Deletes `links` + cascades `documents`, `project_links`, `podcast_queue_items`. | Deletes PDF object prefix (queues `storage_orphans` if deletion fails). |
| **Delete a `Project`** | Deletes `projects` + cascades `project_links`, `project_summaries`. Sets `podcasts.project_id = NULL`. **Keeps** `links` and `podcasts`. | None. |
| **Delete a `Podcast`** | Deletes `podcasts` + cascades `podcast_chunks`. **Keeps** `podcast_runs` and `podcast_budget_months`. | Deletes podcast audio prefix (queues `storage_orphans` on failure). |
| **Delete a `User`** | Cascades `api_tokens`, `mobile_auth_codes`, `projects`, `podcast_queue_items`, `podcasts`. *(Note: `links.user_id` is not an enforced FK, so account deletion logic must remove `links` and PDF storage explicitly.)* | Must delete user's PDF and podcast prefixes explicitly. |

---

## 5. Notable Design Characteristics & Watch-outs

- **Prompt edits don't invalidate cached analyses:** `video_analyses` uses a static `prompt_set = "standard"` key, so updating `prompts` only affects newly analyzed videos unless re-analysis is forced.
- **No FK on `links.user_id`:** Intentional to allow pre-auth legacy rows (`user_id IS NULL`), which means user deletion requires explicit cleanup of `links` and `documents`.
- **Deferred large fields:** `documents.text` and `video_transcripts.segments` are marked `deferred=True` in SQLAlchemy to keep library list queries fast and lightweight.
- **Crash-safe podcast billing:** Before any paid LLM/TTS call, `podcasts.in_flight_micros` records the max possible cost; on restart, `podcast_worker.recover()` marks interrupted jobs safely and retains finished `podcast_chunks` to avoid double billing.

---

## 6. Updates Added on 2026-12-22 (`ef19750` – `bf61e7b`)

- **`users.role`**: Added `role` column (`user` | `admin` | `owner`, default `user`; `OWNER_EMAIL` always resolves to `owner`). Additive startup migration `add_user_columns()` in `migrations.py`.
- **`usage_events`**: Tracks every metered provider call (`gemini_llm`, `gemini_tts`, `fish_tts`, `transcript_api`) and cache hit starting from deployment, with real token counts, volume units, and `cost_micros`.
- **`web_articles`**: Caches extracted readable HTML text for public web articles/blogs (`url_hash` unique SHA-256, `text` deferred).
- **`web_analyses`**: Shared AI analysis of public web articles (`url_hash + language + prompt_set` unique), kept separate from YouTube `video_analyses`.
- **`shared_briefs`**: Unlisted shareable brief links (`/s/<slug>`, unique `slug`, `link_id` FK `ON DELETE CASCADE`, `user_id` FK `ON DELETE CASCADE`). Video and web links only — private PDFs cannot be shared.
- **`app_meta` keys added**: `owner_admin_can_see_costs`, `owner_pricing_overrides`, `admin_rss_plan_policies`, `rss_token:<user_id>`, and `rss_user:<token>` (private Podcast RSS feed tokens, revocable and rotatable).

---

## 7. v1.3.0 Additions — RSS Reader, Scheduled Podcasts, User Inbox & Admin Plan Policies

- **`rss_feeds`**: Per-user subscribed RSS / Atom / YouTube channel feeds (`user_id + feed_url` unique, `site_url`, `kind`: `rss` | `youtube`, `priority_weight` `1..3`, `watermark_at` + `seen_guids` enforcing **"only new posts"** after subscription, and `source_week_counts` for immediate 7-day activity breakdown in the `i` info modal).
- **`project_rss_feeds`**: Many-to-many join (`project_id + feed_id` unique, `ON DELETE CASCADE`) connecting RSS feeds to Projects.
- **`rss_posts`**: Collected new posts (`feed_id + guid` unique, `content_text` `deferred=True`, `word_count`, on-demand or eager `analysis_sections`, and `podcasted_at` tracking audio coverage). Retention per plan (days or `infinite` / `NULL`) is enforced on poll/scheduler passes.
- **`podcast_schedules`**: Per-user timezone-aware automated Morning/Evening podcast configuration (`timezone` IANA zone, `times` `["HH:MM"]`, `grouping_mode`: `global` | `per_project`, `day_mode`: `same_every_day` | `per_day`, `active_days`, `project_ids`, `day_projects`, `min_post_words`, `max_posts_per_episode`, `priority_prompt`, `last_slot_ran`).
- **`user_messages`**: User inbox notifications (`kind`, `title`, `body`, `action_target`, `meta`, `is_read`) powering the red unread badge over the user avatar icon and overflow prioritization prompts when high RSS volume triggers AI header selection.
