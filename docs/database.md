# Brief4you — Database Architecture

**Engine:** Neon PostgreSQL in production (SQLite fallback for local dev/tests).  
**Related:** [`architecture.md`](./architecture.md) · [`product.md`](./product.md)

![Brief4you data ownership model](./assets/data-model.svg)

## 1. Core Ownership Rules

- **Private per user:** `links`, `documents`, `projects`, `project_links`, `podcast_queue_items`, `podcasts`, `podcast_chunks`, `podcast_schedules`, `rss_feeds`, `user_messages`, `chat_messages`, `api_tokens`, `mobile_auth_codes`.
- **Shared global cache (no owner FK):** `video_analyses`, `video_transcripts`, `video_meta`, `video_chapters`, `web_articles`, `web_analyses`. Keyed by video ID / canonical URL + language + prompt set. Deleting a user or link **never** deletes shared cache rows.
- **Key-value settings (`app_meta`):** Stores global/owner JSON settings without schema migrations — including `admin_rss_plan_policies` (`eager_mode_allowed`, `eager_plans`, `retention_days`, `auto_podcast_plans`, **`auto_analyze_capture_plans`**), `admin_chat_models_by_plan`, **`admin_runtime_config`** (live overrides for models, voices, quotas, budgets, and PDF limits; Render env vars stay as defaults), `owner_admin_can_see_costs`, `owner_pricing_overrides`, `ui_texts_version`, and per-user `rss_token:<user_id>`.

## 2. Domains & Tables

- **Identity & Auth:** `users`, `api_tokens` (SHA-256 hashes, 365d lifetime), `mobile_auth_codes` (one-time PKCE codes, 5m TTL).
- **Library & Projects:** `links` (YouTube / PDF / Web), `documents` (owner-only PDF object key, extracted text, `markdown_text` including embedded-image OCR/descriptions, `has_images`, `word_count`), `document_analyses` (per-`(document_id, language, prompt_set)` private analyses and translations, with `origin` `"analysis" | "translation"`), `projects` (with optional `language`, NULL = inherit owner's profile language), `project_links` (many-to-many), `shared_briefs` (unlisted `/s/<slug>` video/web shares).
- **Users:** `users` includes `language`, `preferred_languages` (JSON ordered list of quick-access language codes), `platforms` (JSON list of selected mobile/desktop browser platforms), and `onboarding_completed_at` (NULL triggers the single-screen first-login onboarding).
- **Language Demand:** `language_demand` stores anonymous daily aggregated counters keyed by `(day, platform, lang_code)` with no user ID or IP stored.
- **RSS:** `rss_posts` includes `analysis_language` so cached post summaries stay matched to the requested language.
- **Shared Video & Web Cache:** `video_transcripts` (shared YouTube transcripts, used to ground video chat without exposing a user-facing button), `video_meta`, `video_analyses`, `video_chapters`, `web_articles` (cleaned article text + `word_count`, menus/nav/ads stripped), `web_analyses`.
- **Feeds & Inbox:** `rss_feeds`, `rss_feed_projects`, `rss_posts` (*new posts only* engine, per-plan retention), `user_messages` (unread notifications for scheduled podcasts & alerts).
- **Podcasts & Cost Control:** `podcast_queue_items`, `podcasts`, `podcast_chunks` (private S3/R2 object keys), `podcast_schedules` (multiple named schedules per user, local IANA timezone, optional `feed_ids` JSON list), `podcast_schedule_posts` (per-schedule tracking so posts can appear in multiple independent schedules), `usage_events` (Gemini / TranscriptAPI / Fish metering).
- **Prompts & Config:** `prompts`, `app_meta`.
- **Editable UI Texts:** `ui_texts` (unique `(key, platform, lang)` with `screen`, `value`, `default_value`, `max_length`, `updated_at`, `updated_by`) and `ui_text_history` (previous values pruned to the latest 20 revisions per field).

## 3. Delete & Cascade Behavior

- Deleting a **project** removes only `project_links` memberships; library `links` remain intact.
- Deleting a **PDF link** schedules removal of its private object from S3/R2 storage.
- Deleting a **user account (`DELETE /api/me`)** explicitly deletes all user-owned rows (`app_meta` `rss_token:<uid>`, `chat_messages`, `podcast_queue_items`, `podcast_schedule_posts`, `podcast_schedules`, `user_messages`, `rss_feeds`, `podcasts`, `projects`, `links`, `api_tokens`, `mobile_auth_codes`, and `users`) for full SQLite + PostgreSQL compatibility while keeping shared video caches intact.

## 4. Schema Evolution

Tables are created on FastAPI startup (`models.py`) with small additive compatibility migrations in `migrations.py`. New configurable flags and per-plan policies prefer `app_meta` JSON keys to avoid unnecessary migrations.
