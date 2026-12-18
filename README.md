# Brief4you

**Brief4you** (formerly *Links App*) stores the YouTube videos, PDFs and links you share from your iPhone, the website or Chrome.
For **YouTube videos**, it also gets the video's transcript and asks Google Gemini for a summary, the main insights
and the conclusion (or whatever questions you choose on the **Prompts** page).

- **Backend**: Python + [FastAPI](https://fastapi.tiangolo.com/). It stores links in a **PostgreSQL** database ([Neon](https://neon.tech), free).
- **UI**: a simple [React](https://react.dev/) page (Vite + TypeScript) to view, add, edit and delete links, in **English or French**.
- **Projects**: group your saved videos into projects (a video can be in several) and ask Gemini for one **combined summary** per project.
- **Podcasts**: pick videos of a project and get an audio episode (one narrator or two hosts, 5–20 min, EN/FR) read by Google Gemini or Fish Audio.
- **Chrome extension**: a side panel that saves the YouTube video or PDF you are looking at and shows its chapters, summary,
  main insights and conclusion (see *Step 5f*).
- **Sign-in**: everyone signs in with their **Google account** ([Neon Auth](https://neon.com/docs/auth/overview)). Each person has their own
  library of links; the AI analysis of a video is **shared**, so a video already analysed by someone else appears instantly.
- **Hosting**: one free [Render](https://render.com) web service. The backend also serves the UI, so everything is at **one URL**.
- **AI analysis**: transcripts from [TranscriptAPI.com](https://transcriptapi.com), summaries by Google Gemini (`gemini-3.5-flash-lite`).

```
 iPhone Share Extension ──┐                                         ┌──►  Neon PostgreSQL
 Chrome extension ────────┼──►  Render web service (FastAPI)  ──────┼──►  TranscriptAPI.com (transcript)
 Browser (React UI) ──────┘     https://links-app-xxxx.onrender.com └──►  Google Gemini (summary)
```

What happens when you share a YouTube video:

1. The iPhone (or the web page) sends the URL to `POST /api/links`, with the signed-in user's token.
2. The server adds the link to **your library**. If this video was already analysed in **your language**
   (by you or anyone else), the saved analysis is returned at once (< 1 s).
3. Otherwise it downloads the video's transcript from TranscriptAPI.com (~1 s; saved, so only once per video),
   then sends it to Gemini with the prompts, asking for an answer in your language (~5 s).
4. Gemini's answers are saved (shared by everybody) and sent back in the same response (about **7–15 seconds** in total).
   Other links (not YouTube) are just saved, as before.
5. Right after, the server prepares the video's **chapters** in your language (from the creator's timestamps, or made by AI from
   the timed captions it just downloaded), so they are ready when you open the video.

## Folder structure

```
links-app/
├── backend/
│   ├── app/
│   │   ├── main.py       # FastAPI app: CORS, /health, /api/version, serves the built UI
│   │   ├── routes.py     # /api/me, /api/links and /api/prompts endpoints
│   │   ├── auth_routes.py # sign-in: /api/config, /api/auth/... (web and iPhone)
│   │   ├── auth.py       # checks the sign-in tokens (Neon JWT, app tokens, old X-API-Key)
│   │   ├── users.py      # creates/updates users, admins, moves old links to their owner
│   │   ├── migrations.py # upgrades an existing database at start-up (no data lost)
│   │   ├── analysis.py   # YouTube link -> transcript -> Gemini -> saved (shared) + daily limit
│   │   ├── projects.py   # projects: who owns what, adding/removing videos, the combined summary
│   │   ├── transcript.py # calls TranscriptAPI.com
│   │   ├── podcast_routes.py  # /api/podcasts... endpoints (estimate, create, list, audio, retry, delete, admin prompt)
│   │   ├── podcast_worker.py  # background podcast jobs: script -> audio parts -> one MP3 (state saved in the DB)
│   │   ├── podcast_script.py  # podcast sources, script prompt and safety rules, splitting into audio parts
│   │   ├── tts.py        # text-to-speech: Google Gemini TTS and Fish Audio
│   │   ├── storage.py    # private audio storage (S3-compatible bucket, or a local folder for development)
│   │   ├── budget.py / pricing.py / podcast_costs.py  # shared monthly budget, list prices, cost estimates
│   │   ├── podcast_messages.py / audio.py  # error messages in EN/FR, PCM -> MP3
│   │   ├── gemini.py     # calls Google Gemini (and the default instructions sent to it)
│   │   ├── youtube.py    # recognises YouTube video URLs
│   │   ├── models.py     # database tables (users, links, video_analyses, video_transcripts, projects, prompts, …) + the 3 default prompts
│   │   ├── schemas.py    # request/response formats + URL validation
│   │   ├── database.py   # database connection
│   │   └── config.py     # reads the environment variables (DATABASE_URL, NEON_AUTH_URL, TRANSCRIPT_API_KEY, …)
│   └── tests/            # automated tests (pytest)
├── frontend/             # React UI (src/components/* = UI pieces, src/api.ts = backend calls,
│                         #  src/auth.ts = Google sign-in, src/i18n.tsx = English/French texts)
├── requirements.txt      # Python packages for the server
├── requirements-dev.txt  # + test packages
├── render.yaml           # Render "Blueprint": how to build and start the app
├── .python-version       # Python version used by Render (3.12)
└── .node-version         # Node.js version used by Render to build the UI (24)
```

## The API

### Signing in

Every `/api/...` call (except the sign-in ones below) needs the header `Authorization: Bearer <token>`; without it you get **401**.
The token is an **app token** (starts with `lk_`, valid 1 year) that the server gives after a Google sign-in:

- **Web**: the page signs in with Google through Neon Auth, gets a short-lived Neon JWT, and sends it to `POST /api/auth/session`
  (`Authorization: Bearer <Neon JWT>`) → `{token, token_type: "Bearer", expires_at, user}`. The page keeps `token`.
- **iPhone app**: opens `https://<app>/mobile-login?redirect_uri=linksapp://auth&state=…&code_challenge=…&code_challenge_method=S256`
  in an `ASWebAuthenticationSession`. After the Google sign-in, the page sends the app back to `linksapp://auth?code=…&state=…`
  (or `?error=…&error_description=…&state=…`). The app then calls `POST /api/auth/mobile/token` with
  `{"code": "…", "code_verifier": "…"}` → the same `{token, expires_at, user}`. The code is single-use and valid 5 minutes (PKCE S256).
- The old shared `X-API-Key` header still works for now, as the account in `LEGACY_OWNER_EMAIL` (that person must have signed in once on the website).
  It will be removed once the new iPhone app is released.

| Method | Path | Body | Result |
|---|---|---|---|
| GET | `/health` (no token) | | `{"status":"ok","version":"1.0.0","commit":"<sha>"}` — also used to wake up the server |
| GET | `/api/version` (no token) | | which code the server runs: `{"version", "commit", "commit_short", "commit_source", "branch", "dirty", "repository", "commit_url"}` (see *Which version is running?*) |
| GET | `/api/config` (no token) | | `{"neon_auth_url": "…", "mobile_redirect_uris": ["linksapp://auth"]}` |
| POST | `/api/auth/session` | header `Authorization: Bearer <Neon JWT>` | `{token, token_type, expires_at, user}` (**401** if the JWT is invalid) |
| POST | `/api/auth/mobile/authorize` | header Neon JWT + `{redirect_uri, state, code_challenge, code_challenge_method: "S256"}` | `{redirect_url}` (used by `/mobile-login`; **400** if `redirect_uri` is not allowed) |
| POST | `/api/auth/mobile/token` (no token) | `{"code": "…", "code_verifier": "…"}` | `{token, token_type, expires_at, user}` (**400** *Invalid or expired code*) |
| POST | `/api/auth/logout` | | **204**, the app token stops working |
| GET | `/api/me` | | `{id, email, name, image, language, is_admin, daily_limit, analyses_today}` |
| PATCH | `/api/me` | `{"language": "en"}` or `"fr"` | the updated profile |

### Links and prompts

| Method | Path | Body | Result |
|---|---|---|---|
| GET | `/api/links` | | **your** links, newest first |
| POST | `/api/links` | `{"url": "https://…", "title": "optional", "project_ids"?: [1, 2]}` | **201** + the new link, with its analysis for YouTube videos. **200** + the existing link if this YouTube video is already in your library (see below). **422** if the URL is not http/https |
| GET | `/api/links/{id}` | | the link (**404** if not found or not yours) |
| GET | `/api/links/lookup?url=…` | | your saved link for this page (any YouTube URL form, or the exact URL of an imported PDF); **404** if not saved yet |
| PUT | `/api/links/{id}` | `{"url"?: "…", "title"?: "…"}` (only the fields you send change) | the updated link |
| DELETE | `/api/links/{id}` | | **204** (removes it from your library; the shared analysis stays) |
| POST | `/api/links/{id}/analyze` | | runs the analysis → the link. Everyone can retry a missing or failed analysis; only **admins** can redo a good one (**403** otherwise), except for your own PDFs, which you can always re-analyse. **400** if it is neither a YouTube video nor a PDF |
| PUT | `/api/links/{id}/projects` | `{"project_ids": [1, 2]}` | the link, now in exactly these projects (`[]` = in no project) |
| POST | `/api/links/{id}/projects` | `{"project_ids": [1, 2]}` | the link, **added** to these projects (its other projects are kept; all or nothing; no analysis is run) |
| GET | `/api/links/{id}/transcript` | | the saved transcript `{video_id, language, video_title, text, fetched_at}` (**404** if none). Not shown in the UI; kept out of the link JSON because it can be long |
| GET | `/api/prompts` | | the prompts, in order (**admins only**, **403** otherwise) |
| POST | `/api/prompts` | `{"title": "…", "instruction": "…", "position"?: 4, "enabled"?: true}` | **201** + the new prompt (added at the end if no position) — admins only |
| PUT | `/api/prompts/{id}` | any of `title`, `instruction`, `position`, `enabled` | the updated prompt — admins only |
| DELETE | `/api/prompts/{id}` | | **204** — admins only |

A link looks like this:

```json
{
  "id": 1,
  "url": "https://www.youtube.com/watch?v=9hE5-98ZeCg",
  "title": "Building with Gemini 2.0: Multimodal live streaming",
  "created_at": "2026-12-04T21:30:00Z",
  "updated_at": "2026-12-04T21:30:00Z",
  "video_id": "9hE5-98ZeCg",
  "language": "en",
  "project_ids": [1],
  "analysis_status": "done",
  "analysis_error": null,
  "analysis": {
    "model": "gemini-3.5-flash-lite",
    "generated_at": "2026-12-04T21:30:07Z",
    "language": "en",
    "sections": [
      {"prompt_id": 1, "title": "Summary", "content": "This video is a demonstration of…"},
      {"prompt_id": 2, "title": "Main insights", "content": "* Gemini 2.0 supports…\n* …"},
      {"prompt_id": 3, "title": "Conclusion", "content": "The speaker concludes…"}
    ]
  }
}
```

- `analysis_status` is `"none"` (not a YouTube video: `analysis` is `null`), `"done"`, or `"error"`
  (the link is still saved; `analysis_error` explains what went wrong, e.g. *This video has no captions*.
  If a **Re-analyze** fails, the previous good `analysis` is kept and still returned).
- `content` is **Markdown** (short paragraphs or bullet lists), written in **your profile language** (`language`: English or French).
  A video can have one analysis per language; each user gets the one in their language.
- If you don't give a title, the YouTube video title is used.
- **Same video shared twice**: `youtu.be/ID`, `watch?v=ID&t=42`, `/shorts/ID`, `m.youtube.com/…` are recognised as the same video.
  The server answers at once (no new transcript or Gemini call) with the link already in your library and its analysis, instead of creating a duplicate.
  If it has no analysis yet or an error, it is analysed again.
- **Shared analyses**: analyses are stored per video and language (table `video_analyses`), so when another user adds a video
  that is already analysed in their language, they get it instantly. An admin can redo it (e.g. after editing prompts) with **Re-analyze**.
- **Daily limit**: each user can start `DAILY_ANALYSIS_LIMIT` **new** Gemini analyses per day (default 20; admins have no limit).
  Videos already analysed don't count. Over the limit, the link is still saved and returned with `analysis_status: "error"` and
  `analysis_error: "Daily limit of 20 new analyses reached. Try again tomorrow."`
- **Transcripts are saved** in the database (table `video_transcripts`, one per video) the first time they are downloaded.
  **Re-analyze** reuses the saved transcript: only Gemini is asked again, so no TranscriptAPI credit is used.

A prompt looks like this: `{"id": 1, "title": "Summary", "instruction": "Summarize the video in…", "position": 1, "enabled": true}`

### Projects

A project groups some of **your** links (a link can be in several projects, or in none). Each project can have a
**combined summary**: Gemini reads the saved analyses of its videos (not the transcripts) and writes one overview.

| Method | Path | Body | Result |
|---|---|---|---|
| GET | `/api/projects` | | your projects, sorted by name |
| POST | `/api/projects` | `{"name": "AI"}` (1–100 characters) | **201** + the project (**409** if you already have a project with this name, ignoring case) |
| GET | `/api/projects/{id}` | | the project (**404** if not found or not yours) |
| PUT | `/api/projects/{id}` | `{"name": "New name"}` | the renamed project (**409** if the name is taken) |
| DELETE | `/api/projects/{id}` | | **204**. The videos stay in your library; only the project and its summary are deleted |
| GET | `/api/projects/{id}/links` | | the project's links (same format as `/api/links`), newest first |
| POST | `/api/projects/{id}/links` | `{"link_ids": [3, 5]}` | adds these links (already-added ones are ignored) → the project |
| DELETE | `/api/projects/{id}/links/{link_id}` | | **204** removes the link from the project (not from your library) |
| POST | `/api/projects/{id}/summary` | | writes (or rewrites) the combined summary now → the project. **400** if no video in it has an analysis yet |

A project looks like this:

```json
{
  "id": 1, "name": "AI", "created_at": "…", "updated_at": "…",
  "link_count": 3, "analysed_link_count": 2,
  "summary_status": "done", "summary_error": null, "summary_outdated": false,
  "summary": {"content": "Markdown…", "model": "gemini-3.5-flash-lite", "generated_at": "2026-12-11T11:47:55Z",
              "language": "en", "link_count": 2, "input_truncated": false}
}
```

- **On demand**: the summary is only written when you press **Generate summary** / **Update summary** (`POST …/summary`);
  `generated_at` is the *last refresh* date. It is written in your profile language; English and French summaries are kept separately.
- **Outdated**: `summary_outdated` becomes `true` as soon as videos are added to or removed from the project, or one of their
  analyses is redone. Press **Update summary** to refresh it.
- `summary_status` is `"none"` (never generated in your language), `"done"` or `"error"` (`summary_error` says why; the previous
  summary, if any, is kept and still returned).
- Links without an analysis (not YouTube, or analysis failed) are **skipped**: the summary never starts new video analyses.
  Very long projects are shortened to fit Gemini (`input_truncated: true`).
- Project summaries don't count towards the daily analysis limit.
- Any invalid project or link id (not found or not yours) gives **404** and changes nothing.

### Podcasts

Turn some videos of a project into an audio episode (website and iPhone app). The job runs in the background: create it, then
poll it. All fields, errors and costs are also in the interactive docs at `/docs`.

| Method | Path | Body | Result |
|---|---|---|---|
| GET | `/api/podcasts/options` | | providers (available or not, and why), styles, lengths, shared monthly budget |
| POST | `/api/podcasts/estimate` | same as create | maximum cost, missing sources, budget, `can_generate` |
| POST | `/api/podcasts` | `{"project_id": 1, "link_ids": [3, 5], "provider": "google", "style": "two_hosts", "duration_minutes": 10, "language": "fr"}` | **202** + the podcast (`status` `queued` → `running` → `done` or `error`, with `stage` and `progress.percent`) |
| GET | `/api/podcasts?project_id=1` | | your podcasts, newest first |
| GET | `/api/podcasts/{id}` | | one podcast (poll it every few seconds while it runs) |
| GET | `/api/podcasts/{id}/audio` | | the MP3 (supports `Range` for streaming; `?download=1` to save it as a file) |
| POST | `/api/podcasts/{id}/audio-url` | | `{url, expires_at}`: a private relative link, valid 30 min, that works without the token (`<audio>`, AVPlayer) |
| GET | `/api/podcasts/{id}/script` | | the script that was read aloud |
| POST | `/api/podcasts/{id}/retry` | `{"accept_possible_recharge": true}` (only needed when `error.may_recharge`) | **202**: continues from the saved script and audio parts |
| DELETE | `/api/podcasts/{id}` | | **204**, also deletes the audio file |
| GET / PUT / DELETE | `/api/podcast-prompt` | `{"instruction": "…"}` | admins only: the podcast script prompt (DELETE = back to the default) |
| GET / PUT / DELETE | `/api/podcast-tts-settings` | `{"fish": {"fr": {"roles": {"narrator": {"voice_id": "…", "label": "…", "style": "calm"}}, "speed": 1.0}}}` | admins only: voices, delivery direction and speed per provider and language, plus a preview of exactly what is sent (`?provider=fish&language=fr` on DELETE = back to the defaults) |
| GET | `/api/podcast-voices?provider=fish&language=fr&q=&official=true` | | admins only: voices to choose from (Fish Audio's library or Google's list) |

| GET | `/api/podcast-queue` | | your **podcast list** `{link_ids, items: [{link_id, added_at, link}], max_items}` (items from any project) |
| POST | `/api/podcast-queue` | `{"link_ids": [3, 9]}` | adds your own items → the whole list (**422** `podcast_queue_full`) |
| DELETE | `/api/podcast-queue/{link_id}` / `/api/podcast-queue` | | removes one item → the list / empties it → **204** |

- **Podcast list:** items added with **Add to podcast list** (Chrome extension) are ticked automatically when you open **Podcast**
  in the website, even if they come from different projects. To make a podcast from several projects, send `"project_id": null`
  (or leave it out) with `link_ids`; the old single-project form keeps working. Items are removed from the list once they are in a podcast.
- **Choices:** `provider` `google` or `fish`; `style` `narrator` (one voice) or `two_hosts`; `duration_minutes` 5, 10, 15 or 20;
  `language` `en` or `fr` (optional: your profile language).
- **Sources:** the saved analyses of the chosen videos, plus their stored transcripts when there is room. A chosen video with no
  analysis and no transcript is never skipped silently: the estimate lists it (`missing_link_ids`) and creating the podcast gives **400**
  `missing_sources`. Untick it, or analyse it first. Podcasts never start new video analyses.
- **Script rules:** Gemini only uses the sources, names them, never invents facts or quotes, and points out disagreements. It adapts the
  structure: one video, several videos on one topic (a synthesis by theme) or unrelated videos (one segment each). The video text is
  treated as data, never as instructions.
- **Costs:** `cost.estimated_max_usd` is reserved before starting; `cost.usage_based_usd` is the app's estimate from the measured use
  at public list prices. `cost.provider_reported_usd` is `null` because neither Google nor Fish Audio returns a price per request.
  **These are app estimates, not your invoice.**
- **Shared budget:** all users share `PODCAST_MONTHLY_BUDGET_USD` (default $50) per calendar month (UTC). A podcast that could go over it
  is refused with **402** `budget_exhausted`. One podcast at a time per user (**409** `podcast_in_progress`). No daily limit.
- **Length:** the script is sized from the speaking rate *measured* on the last finished podcasts of the same provider, language
  and style (words per minute), and Gemini gets one extra call to lengthen a script that comes out more than 15 % short. Each
  podcast then reports `length` (`target_seconds`, `actual_seconds`, `ratio`, `status` `ok` / `short` / `long`, `reasons` and a
  `message`). It is a target, not a guarantee: a voice can speak faster or slower than planned, and when the chosen videos don't
  contain enough material (the estimate warns with `length.warning` `thin_sources`), the episode is shorter rather than padded
  with invented content.
- **Voices:** each podcast keeps the voices it was started with (`voices`: speaker names, voice id, label, direction).
- **Errors** are `{"detail": "message in your language", "code": "budget_exhausted", …}`. If a provider is just busy (503/429), the app
  retries twice by itself (no charge). If a request got no answer (timeout or server restart), the provider may still have billed it:
  the app counts its maximum, and **Retry** asks you to confirm because it may be billed again.

### PDF documents

A PDF is a normal library item: a link with `"source_type": "pdf"` and an extra `document` object (file name, size, pages,
text layer, what the last analysis covered). All the link, project, summary and podcast endpoints above accept PDFs. Only these are new:

| Method | Path | Body | Result |
|---|---|---|---|
| POST | `/api/documents?filename=a.pdf&project_ids=3` | the raw PDF bytes, `Content-Type: application/pdf` (not multipart) | **201** + the link (**200** + your existing link if you already imported the same file) |
| POST | `/api/documents?filename=a.pdf&source_url=https://…/a.pdf` | the raw PDF bytes | same as above; used by the Chrome extension for a PDF behind a login: it downloads it with your browser and keeps its web address |
| POST | `/api/documents/from-url` | `{"url": "https://…/file.pdf", "title"?: "…", "project_ids"?: [3]}` | same as above; the server downloads the PDF |
| GET | `/api/links/{id}/document` | | the PDF (`?download=1` to save it). Needs your token; supports `Range` |

- The import does not run the AI analysis: call `POST /api/links/{id}/analyze` next (the website does it for you).
- A PDF and its analysis are **private** to its owner (unlike video analyses, they are never shared between users).
- Errors are `{"detail": "message in your language", "code": "pdf_encrypted"}`; codes: `url_not_allowed`, `too_many_redirects`,
  `length_required`, `pdf_too_large`, `not_pdf`, `url_not_pdf`, `pdf_encrypted`, `pdf_malformed`, `pdf_empty`,
  `pdf_too_complex`, `download_failed`, `storage_not_configured`, `storage_failed`, `pdf_url_readonly`,
  `url_requires_login` (**422**: the site asked for a login; the Chrome extension then offers to download it with your browser).

### Player, chapters and thumbnails

Every link also has `thumbnail_url` (YouTube picture, `null` for PDFs and web pages), `duration_seconds` and `embeddable`
(`false` when YouTube says the owner blocked playback on other sites; it is only a hint).

| Method | Path | Body | Result |
|---|---|---|---|
| GET | `/api/links/{id}/chapters` | | the saved chapters (free, never calls a provider). `status`: `none`, `pending`, `done`, `unavailable`, `error` |
| POST | `/api/links/{id}/chapters` (`?force=true` to redo, admins only) | | makes the chapters if needed (can take up to a minute) and returns them |
| GET | `/api/display-settings` | | library view defaults: `default_library_view` (`list`, `thumbnails`, `gallery`), `list_thumbnail_width`, `gallery_card_min_width` |
| PUT / DELETE | `/api/display-settings` | same fields | **admins only**: change / restore the defaults |
| GET / PUT / DELETE | `/api/chapter-prompt` | `{"instruction": "…"}` | **admins only**: the instruction used for AI chapters |
| GET | `/api/extension-settings` | | texts shown by the Chrome extension: `podcast_started_text` and `open_link_label`, each `{"en": "…", "fr": "…"}` |
| PUT / DELETE | `/api/extension-settings` | same fields | **admins only**: change / restore the texts |

- New videos get their chapters **during the first analysis**, in the user's profile language (creator titles are translated
  by a small Gemini call when needed; `translated: true`). Older videos still get them the first time they are opened.
- Chapters come **from the creator** when the video description lists timestamps (`0:00 Intro`, …), otherwise **made by AI** from
  the timed captions. Each AI chapter starts exactly where a caption starts; nothing is invented when there are no captions
  (`status: "unavailable"`). YouTube's own automatic chapters are not available to apps, so they are never used.
- Errors: `404`, `409 not_a_video` (PDF/web page), `429 daily_limit`, `503 provider_*` (temporary, with `retryable: true`).

Interactive API docs are available at `/docs` (click **Authorize** and paste an app token to try the endpoints).

---

## Deploy it for free (step by step)

You need 3 free accounts: **GitHub**, **Neon** and **Render**. No credit card is required for the free plans used here.

### Step 1 — Create the database on Neon

1. Go to <https://neon.tech> and sign up (you can use "Sign up with GitHub").
2. Create a project (any name, e.g. `links`; choose the region closest to you, e.g. *Europe (Frankfurt)*).
3. On the project dashboard click **Connect**. Copy the **connection string**. It looks like:
   ```
   postgresql://neondb_owner:AbC123...@ep-cool-name-123456-pooler.eu-central-1.aws.neon.tech/neondb?sslmode=require
   ```
4. Keep it somewhere safe (it contains a password). This is your **`DATABASE_URL`**.

You do not need to create any table: the app creates the `links` table automatically the first time it starts.

### Step 2 — Choose an API key (old iPhone extension only)

Users now sign in with Google (Step 4b). The shared API key is only still used by the **old** iPhone Share Extension,
as the account `LEGACY_OWNER_EMAIL`. You can skip it for a new install. To make one, in the macOS Terminal:

```bash
openssl rand -hex 32
```

Copy the result. This is your **`API_KEY`**.

### Step 2b — Get the two AI keys

**TranscriptAPI key** (gets the YouTube transcripts):

1. Go to <https://transcriptapi.com> and sign up (new accounts get free credits; 1 video = 1 credit).
2. Open <https://transcriptapi.com/dashboard/api-keys> and create a key. Copy it.
   This is your **`TRANSCRIPT_API_KEY`**. When the free credits run out, pick a plan on <https://transcriptapi.com/billing>.

**Google Gemini key** (writes the summaries):

1. Go to <https://aistudio.google.com/apikey> and sign in with a Google account.
2. Click **Create API key** and copy it. This is your **`GEMINI_API_KEY`**.

Keep both keys secret: never put them in the code or on GitHub, only in Render (next steps).

### Step 2c — Podcast keys and private storage (optional)

Podcasts work with **Google** (it uses `GEMINI_API_KEY` from Step 2b, nothing more) and/or **Fish Audio**. Until its setup is done,
each button is greyed out with the reason.

**Fish Audio key** (only for *Create podcast with Fish Audio*):

1. Go to <https://fish.audio>, sign up and add credit (pay as you go; about $15 per million characters of text).
2. Open <https://fish.audio/app/api-keys>, create a key and copy it. This is your **`FISH_API_KEY`**.

**Private storage for the audio** (needed in production): Render's disk is wiped at each restart and the database is not made
for big files, so the MP3 files go into a **private** bucket. Cloudflare R2 has a free tier (10 GB):

1. Sign up at <https://dash.cloudflare.com>, open **R2 Object Storage** and create a bucket (e.g. `links-podcasts`).
   Leave **Public access** turned off.
2. In R2, click **Manage R2 API Tokens** → **Create API token** → permission **Object Read & Write**, limited to this bucket.
3. Copy the four values: **`S3_ENDPOINT_URL`** (`https://<account-id>.r2.cloudflarestorage.com`),
   **`S3_BUCKET`** (the bucket name), **`S3_ACCESS_KEY_ID`** and **`S3_SECRET_ACCESS_KEY`**.

(Any S3-compatible storage works, e.g. Backblaze B2 or AWS S3: use its endpoint and keys.)

**Check the bucket (free, no AI call):** after deploying, open `https://<your-app>/docs`, click **Authorize** (as the admin),
then run **POST /api/podcast-storage-check**. `"ok": true` means the app can write, read and delete in the bucket. Otherwise
`detail` says why:
- `AccessDenied`: the token is not **Object Read & Write** on *this* bucket. Create a new one in R2.
- `InvalidAccessKeyId` / `SignatureDoesNotMatch`: the two keys are swapped or wrong. Use the **Access Key ID** and
  **Secret Access Key** that R2 shows when you create the token, not the "Token value".
- `NoSuchBucket`: `S3_BUCKET` doesn't match the bucket name exactly.
- `EndpointConnectionError` / `ConnectTimeoutError`: `S3_ENDPOINT_URL` is wrong. It must look like
  `https://<account-id>.r2.cloudflarestorage.com`.

After changing a value in Render, wait for the restart and run the check again.

**Set spending limits at the providers too.** The app's $50/month budget is an estimate from public prices, not an invoice. Create a
**budget alert** in Google Cloud Billing for your Gemini key, and only add to Fish Audio the credit you are ready to spend.

### Step 3 — Put the code on GitHub

1. On <https://github.com/new> create a **new, empty** repository (e.g. `links-app`; *Private* is fine). Do **not** add a README or .gitignore there.
2. In the Terminal, go into this `links-app` folder and run (replace `YOUR-USERNAME`):
   ```bash
   cd path/to/links-app
   git init
   git add .
   git commit -m "Links app"
   git branch -M main
   git remote add origin https://github.com/YOUR-USERNAME/links-app.git
   git push -u origin main
   ```
   The `.gitignore` file makes sure local-only folders (`.venv`, `node_modules`, `frontend/dist`, the local database) are **not** uploaded.

### Step 4 — Deploy on Render

1. Go to <https://render.com> and sign up with your GitHub account.
2. Click **New +** → **Blueprint**. Connect GitHub if asked and select your `links-app` repository.
3. Render reads `render.yaml` and shows one service, `links-app` (plan *Free*). It asks for these values:
   - `DATABASE_URL` → paste the Neon connection string (Step 1)
   - `NEON_AUTH_URL` → leave empty for now; you'll get it in Step 4b
   - `API_KEY` → paste your API key (Step 2), or leave empty
   - `TRANSCRIPT_API_KEY` and `GEMINI_API_KEY` → paste the keys from Step 2b
4. Click **Apply** / **Deploy Blueprint**. The first build takes a few minutes (it installs Python packages and builds the UI). Wait until the service shows **Live**.
5. Your app URL is shown at the top of the service page, e.g. `https://links-app-xxxx.onrender.com`.

<details>
<summary>Alternative: create the service by hand (without Blueprint)</summary>

**New +** → **Web Service** → choose the repository, then:

- Language / Runtime: **Python 3**
- Build Command: `pip install -r requirements.txt && npm ci --prefix frontend && npm run build --prefix frontend`
- Start Command: `uvicorn app.main:app --app-dir backend --host 0.0.0.0 --port $PORT`
- Instance type: **Free**
- Environment variables: `DATABASE_URL`, `NEON_AUTH_URL`, `TRANSCRIPT_API_KEY`, `GEMINI_API_KEY` (as above),
  and optionally `API_KEY`, `GEMINI_MODEL`, `ADMIN_EMAILS`, `DAILY_ANALYSIS_LIMIT` (see `render.yaml`)
- Advanced → Health Check Path: `/health`
</details>

To change a value later: Render → your service → **Environment** → edit → **Save, rebuild, and deploy**.

**Already deployed before the AI analysis existed?** Render does not ask for new secrets on an existing service. Add them by hand:

1. Open <https://dashboard.render.com> → click your `links-app` service → **Environment** (left menu).
2. Click **+ Add Environment Variable** and add `TRANSCRIPT_API_KEY` with your TranscriptAPI key.
3. Click **+ Add Environment Variable** again and add `GEMINI_API_KEY` with your Gemini key.
4. Click **Save, rebuild, and deploy**. Wait until the service is **Live** again.

The new database tables (`prompts`, `link_analyses`) and the 3 default prompts are created automatically at start-up;
your existing links are kept.

### Step 4b — Turn on Google sign-in

Do this once. You'll copy 3 values along the way: the **Auth URL** (Neon), and the **Client ID** and **Client secret** (Google).
Replace `https://links-app-xxxx.onrender.com` with your Render URL.

The `neon` CLI can also do steps A and C (`neon neon-auth enable`, `domain add`, `oauth-provider update --provider-id google`,
and `config email-password update --enabled=false` to keep sign-in Google-only).

**A. Neon: turn on Auth**

1. Go to <https://console.neon.tech>, open the project your app uses (the one in `DATABASE_URL`) and select the branch in `DATABASE_URL` (usually **production**).
2. Click **Auth** in the left menu, then **Enable Auth**.
3. In the Auth **Configuration / Settings** page:
   - Copy the **Auth URL**, e.g. `https://ep-xxxx.neonauth.eu-central-1.aws.neon.tech/neondb/auth`. This is **`NEON_AUTH_URL`**.
   - Set the **Application name** to `Links`.
4. Under **Domains**, add `https://links-app-xxxx.onrender.com` (no `/` at the end).
5. Under **OAuth providers**, click Google's **⋮ → Configure**. Note the **callback URL** shown (`<Auth URL>/callback/google`) and keep the dialog open.

**B. Google Cloud: create your own Google login** (so the sign-in screen says *Links*, not a shared Neon app)

1. Go to <https://console.cloud.google.com> → **Select a project → New project**, name it `Links app`, create it.
2. Open **Google Auth Platform** (APIs & Services → OAuth consent screen) → **Get started**:
   app name `Links`, your Gmail as support and contact email, audience **External** → **Create**.
3. **Branding** → **Authorized domains** → add `links-app-xxxx.onrender.com` (the full host: `onrender.com` alone is refused).
   Then, under **App domain**, set the home page `https://links-app-xxxx.onrender.com/`, the privacy policy
   `https://links-app-xxxx.onrender.com/privacy` and the terms `https://links-app-xxxx.onrender.com/terms`
   (public pages built into the app, in English and French; they only exist once this version is deployed).
4. **Audience** → **Publish app** (status *In production*). Google refuses until Branding is complete; until then, stay in
   **Testing** and add your Gmail under **Test users** (only listed test users can sign in).
   Only the email and profile are used, so Google does not need to review the app.
5. **Clients → Create client** → type **Web application**, name `Links web (Neon)`:
   - Authorized JavaScript origins: `https://links-app-xxxx.onrender.com`
   - Authorized redirect URIs: the callback URL from A5 (`…/neondb/auth/callback/google`)
   - **Create**, then copy the **Client ID** and **Client secret**.
   - No iOS client is needed: the iPhone app signs in through the website (`/mobile-login`).

**C. Neon: use your Google login**

1. Back in the dialog from A5, paste the Client ID and Client secret and save. The "shared credentials" badge disappears.
2. Once everything works, turn **Allow Localhost** off on the same page.

**D. Render: tell the server**

Render → your service → **Environment** → add `NEON_AUTH_URL` = the Auth URL → **Save, rebuild, and deploy**.
Optional (they already have defaults, see `render.yaml`): `ADMIN_EMAILS` (who can edit prompts; comma-separated),
`DAILY_ANALYSIS_LIMIT` (new analyses per user per day, `0` = no limit), `DAILY_CHAPTER_LIMIT` (new chapter lists per user per day,
`0` = no limit), `LEGACY_OWNER_EMAIL`, `MOBILE_REDIRECT_URIS`.

**E. First sign-in**

Open the app and click **Continue with Google** with the account in `LEGACY_OWNER_EMAIL` (default `jack.roubaud@gmail.com`).
All links saved before sign-in existed move into that library automatically, with their analyses. Anyone else with a Google
account can now sign up and gets an empty library.

### Step 4c — Turn on podcasts

In Render → your service → **Environment**, add the values from Step 2c: `FISH_API_KEY` (optional), `S3_ENDPOINT_URL`, `S3_BUCKET`,
`S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY`. Optional: `PODCAST_MONTHLY_BUDGET_USD` (default `50`).
Click **Save, rebuild, and deploy**. The new tables are created automatically at start-up; existing data is not touched.
Until the bucket is set, the Podcasts page says that storage is not configured and nothing can be generated.

### Step 5 — Open the UI

Open `https://links-app-xxxx.onrender.com` in your browser and click **Continue with Google** (you stay signed in on this browser).
You can now add, edit, delete and click on links. Use **EN / FR** at the top or the **Profile** page to change the language
of the page and of new analyses (a new user starts with the browser's language).

When you add a YouTube link, wait ~10 seconds: the link then appears with its **AI analysis** (click it to open or close it).
If something went wrong, the reason is shown next to the link; press **Retry** to try again.

### Step 5a — Group videos into projects

Click **Projects** at the top of the page:

1. Type a name (e.g. *AI*) and press **Create project**.
2. Add videos: open the project and use **Add videos from your library**, or on the **Links** page press **Projects** next to
   a link and tick the projects it belongs to. When you add a new link, you can also tick projects under the URL field.
3. In the project, press **Generate summary**: after a few seconds, Gemini's combined summary of the project's videos appears,
   with its *Last refresh* date. If you then add or remove videos, the summary is marked **Outdated**: press **Update summary**.

**Rename** or **Delete** a project from its page (deleting a project never deletes your links).
The new tables (`projects`, `project_links`, `project_summaries`) are created automatically when the server starts; nothing to set up.

### Step 5b — Customise the prompts

Click **Prompts** at the top of the page (only shown to admins, see `ADMIN_EMAILS`). The prompts are the same for everybody. Each prompt becomes one section of every analysis
(by default: *Summary*, *Main insights*, *Conclusion*). You can:

- **Add** a prompt: give it a section title (e.g. *Key quotes*) and an instruction for Gemini
  (e.g. *List the 3 most memorable quotes of the video, word for word.*).
- **Edit** the title or the instruction of a prompt.
- **Reorder** prompts with ↑ / ↓ (sections appear in this order).
- **Disable** a prompt (untick *Enabled*) to skip it without deleting it, or **Delete** it.

Changes apply to videos analysed from now on. For an older video, press **Re-analyze** (admins) to redo it with the current prompts.
Gemini answers in the user's language (English or French), in Markdown (short paragraphs or bullet lists).

### Step 5c — Make a podcast

1. Click **Podcasts** at the top, then a project.
2. Tick the videos to include (a video without analysis or transcript is flagged in red), then choose **One narrator** or
   **Two hosts**, the length (5 to 20 min) and the language.
3. Each button shows the maximum cost. Press **Create podcast with Google** or **Create podcast with Fish Audio**.
4. It takes a few minutes; you can leave the page. When it's ready, the MP3 downloads automatically (if the browser blocks it,
   press **Download**). Your podcasts are listed with **Play**, **Download**, **Retry** (after an error) and **Delete**.

Under each podcast you see its real length next to the target (e.g. *4:26 (target 5 min)*) and its voices. If it is clearly
shorter or longer, a line says why (script too short, voice faster or slower than planned, or not enough material in the videos).

**Admins** can change how the episodes are written: **Prompts** page → **Podcast script prompt** → edit → **Save**
(**Reset to default** brings back the original). The safety rules (only the sources, no invented facts or quotes) are always added.

**Admins** can also choose the voices: **Prompts** page → **Podcast voices**.

1. Pick the provider (**Google** or **Fish Audio**) and the language (**English** or **Français**).
2. For each speaker (*Narrator*, *Host A*, *Host B*), type a voice id or press **Find a voice**, listen to the sample (Fish Audio)
   and press **Use**. Optionally add a short **delivery direction** (e.g. *warm, calm radio host*).
3. Fish Audio only: set the **Speed** (1 = normal; 0.9 = a bit slower, so a bit longer).
4. Press **Save**. **Restore defaults** brings back the original voices for that provider and language. Open
   **What is sent with each part of a podcast** to see the exact request (the podcast text is replaced by a placeholder; keys
   are never shown).

What each provider gets besides the text:
- **Google (Gemini TTS):** a voice per speaker, the language (`en-US` / `fr-FR`) and your direction as a style note. The accent
  comes from the voice: the French defaults are Google's Paris French voices `fr-fr-podcaster-9` (female) and `fr-fr-podcaster-2`
  (male). No speed setting.
- **Fish Audio:** there is no separate prompt field. It gets a voice id per speaker (`reference_id`), the speed, and your direction
  written in `[square brackets]` before each paragraph or turn (not read aloud). Its `language` setting only changes how numbers
  are read; the accent comes from the voice. That's why a French podcast needs French voices: the defaults are the Fish Official
  voices Clémence and Mathieu. Prefer *Fish Official* voices: the public library also contains clones of real people, which must not
  be used to imitate them.

A podcast keeps the voices it was started with, even if you change them later (Retry uses the same voices). The old environment
variables `GEMINI_TTS_VOICE_*` and `FISH_VOICE_*` still work, but only as defaults; the Prompts page is easier.

### Step 5d — Import PDFs

PDFs use the same private bucket as podcasts (Step 2c), so set up the `S3_…` variables first. Then, on **Links** (or inside a project):

1. Open **Import a PDF**, then either **Choose a PDF file** from your computer or phone and press **Import file**, or paste a public
   address (`https://…/report.pdf`) and press **Import from address**. Tick projects to add it to them at the same time.
2. The site then summarises it with the same prompts as videos (Summary, Main insights, Conclusion), in your language.
   Click the PDF's title to read it, or **Download** to save it.
3. In a project, PDFs are included in the **project summary**, and you can tick them in **Podcasts** next to the videos:
   the script says which ideas come from which document or video.

Good to know:
- **Limits:** 20 MB per file (`PDF_MAX_MB`). Password-protected, damaged or empty PDFs are refused with a clear message, and nothing is saved.
- **Scanned PDFs** (photos of pages, no selectable text) are kept. When you analyse them, Gemini reads the page images itself
  (there is no separate OCR service), for up to 100 pages and 14 MB (`PDF_SCAN_MAX_PAGES`, `PDF_SCAN_MAX_MB`). That costs about
  560 tokens per page, roughly $0.02 for 100 pages with gemini-3.5-flash-lite at list price. A longer partly scanned PDF is
  analysed from its text only, and the site says how many image pages were **not** covered.
- **Very long documents:** at most 1,000,000 characters of text are kept, and an analysis reads at most 300,000 characters, taken
  evenly from the whole document. The site shows a note when this happens.
- **Privacy:** the file is stored privately in your bucket (no public link) and only you can open it. **Removing a PDF from a project
  keeps it** in your library; **Delete** removes it from the database and from the bucket.
- **Safety:** imports from an address only reach public web servers (no private or local network addresses, at most 5 redirects,
  30 seconds), so the server can't be tricked into fetching internal resources.

### Step 5e — Watch videos, read PDFs, jump to chapters

On **Links**, press the round **▶** on a video (or the page icon on a PDF):

1. A **video** plays right in the page, with its **chapters** beside it. Click a chapter to jump there; the current one is highlighted.
   The first time you open an older video the site prepares its chapters (up to about a minute); after that they open instantly.
   A badge says **From the creator** (timestamps written in the video description) or **Made by AI** (from the timed captions).
   If the creator blocked playback outside YouTube, the site offers **Open on YouTube** instead, and chapters open YouTube at that moment.
2. A **PDF** opens in a reader inside the page, with **Open in a new tab** and **Download**.
3. Above the list, choose **List**, **Thumbnails** (small pictures) or **Gallery** (big cards). Your choice is remembered in this browser.

Admins, on the **Prompts** page:
- **Chapter instruction**: how AI chapters are written (number, title length…). **Restore default** puts the original back.
- **Library display**: the default view for everyone and the picture sizes (small thumbnail width 60–200 px, gallery card
  width 160–480 px). Pictures always keep the 16:9 YouTube shape.

Cost: the first time chapters are made for a video, the site uses 1 TranscriptAPI credit to read the description; if the creator
gave no chapters it uses 1 more for timed captions (older videos only) and one small Gemini call (about $0.001). Each user can make
`DAILY_CHAPTER_LIMIT` new chapter lists per day (default 20; admins have no limit). Opening saved chapters is free.

### Step 5f — Install the Brief4you Chrome extension

The extension lives in `frontend/extension`. Chrome needs the *built* version:

1. In the Terminal: `cd frontend && npm install && npm run build:extension`. This creates the folder `frontend/dist-extension`.
2. In Chrome, open `chrome://extensions` and switch on **Developer mode** (top right).
3. Click **Load unpacked** and choose the folder `frontend/dist-extension`.
4. Click the puzzle icon in the toolbar and **pin** Brief4you. Click its icon: the side panel opens.
5. Click **Sign in to Brief4you** and choose your Google account (same account as the website).

What it does:
- On a **YouTube video** or a **PDF**, the panel saves it to your library (if it isn't there yet) and starts the analysis:
  a spinner, then a green check, then *Open in Brief4you*. Below: the projects (tick to add, **+ Project** to create one),
  **Add to podcast list**, **Create podcast** (opens the podcast settings), the **chapters** (click one to jump in the video),
  then the summary, main insights and conclusion.
- On YouTube there is also an **Add to Brief4you** button under the player, and on any link a right-click
  **Add to Brief4you** (a notification and a green badge confirm it).
- On another page: **Import a PDF from my computer**. The bottom of the panel lists your last 3 items (analysing / ready).
- A PDF that needs a login: the panel asks **each time** before downloading it with your browser and sending it to Brief4you.

Good to know:
- Saving a new video or PDF starts a paid analysis (the daily limit applies), just like sharing it from the iPhone.
- Admins can change the sentence shown after **Create podcast** and the link label on **Prompts → Chrome extension texts**.
- The extension talks to `https://links-app-m5g7.onrender.com`. To try it against your own computer, build it with
  `VITE_EXTENSION_BACKEND=http://127.0.0.1:8000 npm run build:extension`.
- Sign-in returns to `https://hfpfdchkdmadlckjlgebfddoongpblpp.chromiumapp.org/` (the ID fixed by the `key` in the manifest).
  If you publish on the Chrome Web Store, the ID changes: put the new address in `EXTENSION_REDIRECT_URIS` on Render.
- After pulling new code, run `npm run build:extension` again and click the reload arrow on `chrome://extensions`.

### Step 6 — Test with curl (optional)

Get an app token: sign in on the web page, open the browser's developer tools → **Console** and type
`localStorage.linksToken`. Then in the Terminal (replace the URL and token):

```bash
APP=https://links-app-xxxx.onrender.com
TOKEN=lk_your-token

curl $APP/health                                                  # {"status":"ok","version":…,"commit":…}
curl -H "Authorization: Bearer $TOKEN" $APP/api/me                # your profile
curl -H "Authorization: Bearer $TOKEN" $APP/api/links             # your links
curl -X POST -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
     -d '{"url":"https://www.youtube.com/watch?v=dQw4w9WgXcQ","title":"Test"}' $APP/api/links   # create
curl -X DELETE -H "Authorization: Bearer $TOKEN" -i $APP/api/links/1   # delete -> 204
curl -i $APP/api/links                                            # no token -> 401
```

### Step 7 — Connect the iPhone Share Extension

Sign in once in the **Links** iPhone app (it opens `/mobile-login`, see *Signing in* above); the app keeps its token in a keychain shared with the
Share Extension. (The old extension sends the `API_KEY` instead.) When you share a video, it calls `POST /api/links` and the link appears in your library.
For a YouTube video the answer already contains the analysis; it takes about 7–15 s (plus up to a minute if the server was asleep), so the extension should wait up to 90 s for the answer.

---

## Which version is running?

Every page of the website shows two lines at the bottom:

- **Website 1.0.0 · d3ba5ff**: the version of the page in your browser and the Git commit it was built from.
- **Server 1.0.0 · d3ba5ff**: the version and commit the backend is running. On Render the commit comes from Render itself
  (`RENDER_GIT_COMMIT`, the commit it deployed), so it is the real one, not a number typed by hand. Click it to open that
  commit on GitHub.

If both lines show the same commit, the website and the server run the same code. If they differ (an old tab still open
after a deploy), the footer says so: reload the page. When something can't be known, it says *commit unknown* or
*Server: version unavailable* instead of guessing. The iPhone app reads the same information from `GET /api/version`.

To compare the three places:

1. **What's deployed:** the *Server* line, or `curl https://links-app-m5g7.onrender.com/api/version` (`commit`).
2. **What's on GitHub:** the latest commit on the `main` branch of `Jackkk/links-app`
   (or `git ls-remote personal main` on your computer).
3. **What's on your computer:** `git rev-parse HEAD` in this folder. A locally running server shows the same commit,
   plus *(+ uncommitted changes)* when you have edits that aren't committed yet.

The same commit in all three places means they are identical. A new deploy takes a few minutes on Render, so the
*Server* line changes only once Render shows the deploy as *Live*.

**The version number** (1.0.0) is in the `VERSION` file at the top of the repository. It is a human-friendly label: change it
by hand when you release something notable (for example 1.1.0 for a new feature, 1.0.1 for a fix), commit, and push. The
commit next to it is always exact, even if you forget to change the number.

## Good to know about the free tier

- **The server sleeps.** On Render's free plan the service goes to sleep after **~15 minutes without requests**. The next request wakes it up, which takes about **30–60 seconds** (cold start). After that it is fast again. The UI shows "Loading…" during that time; the Share Extension should call `GET /health` first and wait for it.
- **Podcasts and restarts.** Podcasts are made in the background by the web server itself. If Render restarts it (new deploy
  or crash) while a podcast is being made, the podcast shows *"The server restarted…"*: press **Retry**. Finished parts are kept
  and not requested again (only a request that was in flight at that moment might be billed twice; Retry then asks you first).
  A fully reliable background service would need a paid Render *Background Worker* (not set up here).
- Neon's free database also pauses when idle, but wakes up in under a second.
- Render's free plan includes 750 hours/month — enough for one service running all month.
- Pushing new code to the `main` branch on GitHub automatically redeploys the app.

## Run it on your computer (optional)

Requirements: Python 3.11+ (3.12 recommended; the macOS built-in `python3` is too old — install one from <https://www.python.org/downloads/> or with `brew install python@3.12`) and Node.js 22.12+. Without `DATABASE_URL`, the app uses a local SQLite file (`backend/links.db`), so no database setup is needed.

```bash
cd links-app
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt

npm ci --prefix frontend && npm run build --prefix frontend   # build the UI

export NEON_AUTH_URL=https://ep-xxxx.neonauth.….aws.neon.tech/neondb/auth   # Step 4b (keep "Allow Localhost" on in Neon)
export TRANSCRIPT_API_KEY=your-transcriptapi-key   # optional: without it, YouTube links get an "error" analysis
export GEMINI_API_KEY=your-gemini-key              # optional, same
uvicorn app.main:app --app-dir backend --reload
```

(Tip: instead of typing the keys, you can put the two `export …` lines in a file outside the project, e.g.
`~/.config/video-insights/.env`, and run `set -a; source ~/.config/video-insights/.env; set +a` before `uvicorn`.)

Open <http://localhost:8000> (UI, sign in with Google) or <http://localhost:8000/docs> (API docs).

Run the automated tests (they never call Neon, TranscriptAPI or Gemini: those calls are replaced by fakes, so no key or credit is needed):

```bash
cd backend && python -m pytest
```

To work on the UI with live reload, keep the backend running and in a second terminal run `npm run dev --prefix frontend`, then open <http://localhost:5173> (API calls are forwarded to port 8000).

## Troubleshooting

| Problem | What to check |
|---|---|
| *Sign-in is not configured on the server yet* | `NEON_AUTH_URL` is missing in Render → Environment (Step 4b D). |
| Google says *redirect_uri_mismatch* | In Google Cloud → Clients, the redirect URI must be exactly `<NEON_AUTH_URL>/callback/google`. |
| After Google you come back signed out, or Neon says the domain is not trusted | Add your Render URL (no `/` at the end) under **Domains** in Neon Auth (Step 4b A4). In Safari, allow cross-site cookies or try another browser. |
| *Your session has expired* / curl returns 401 | Sign in again. For curl, use a fresh `lk_…` token. |
| Old iPhone extension gets *Sign in once on the website with Google* | The `LEGACY_OWNER_EMAIL` account must sign in once on the website; `API_KEY` must match Render. |
| *Daily limit of 20 new analyses reached* | Wait until tomorrow (UTC), or raise `DAILY_ANALYSIS_LIMIT` in Render (admins have no limit). |
| 422 when adding a link | The URL must start with `http://` or `https://`. |
| First request is very slow | Normal on the free plan: the server was asleep (see above). |
| Deploy fails with a database error | Check `DATABASE_URL` is the full Neon string (starting with `postgresql://` and ending with `?sslmode=require`). |
| Page shows `{"message": "Brief4you API is running. UI not built yet…"}` | The UI build step did not run; check the Build Command in Render. |
| Analysis error *TRANSCRIPT_API_KEY / GEMINI_API_KEY is not set* | Add the key in Render → Environment (see Step 4), then **Retry**. |
| *TranscriptAPI rejected the API key* / *Gemini rejected the API key* | The key was mistyped or revoked: copy it again from the dashboard (Step 2b). |
| *TranscriptAPI: no credits left* | Buy credits or a plan on <https://transcriptapi.com/billing>. |
| *This video has no captions* / *age-restricted* / *private* | YouTube gives no transcript for this video, so it cannot be analysed. |
| *rate limit* / *quota* / *temporarily unavailable* | Too many requests for now: wait a minute and press **Retry**. |
| *Gemini model '…' was not found* | Check `GEMINI_MODEL` in `render.yaml` (default `gemini-3.5-flash-lite`). |
| Analysis says *No enabled prompts* | An admin must enable or add at least one prompt on the **Prompts** page. |
| On a company network, local runs fail with *Could not reach TranscriptAPI (ConnectError)* | The network inspects HTTPS. Export your Mac's certificates: `security find-certificate -a -p /Library/Keychains/System.keychain /System/Library/Keychains/SystemRootCertificates.keychain > /tmp/ca.pem` and run with `export SSL_CERT_FILE=/tmp/ca.pem`. Not needed on Render. |

## Building a modern UI later

The backend and the UI are independent: the UI only talks to the API through `frontend/src/api.ts`. You can restyle or replace the components in `frontend/src/components/` (or add a UI library such as Tailwind or shadcn/ui) without touching the backend. To host a UI elsewhere, build it with `VITE_API_BASE_URL=https://links-app-xxxx.onrender.com` — CORS is already enabled.
