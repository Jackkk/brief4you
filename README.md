# Links App

A small app that stores the links (e.g. YouTube URLs) you share from your iPhone.
For **YouTube videos**, it also gets the video's transcript and asks Google Gemini for a summary, the main insights
and the conclusion (or whatever questions you choose on the **Prompts** page).

- **Backend**: Python + [FastAPI](https://fastapi.tiangolo.com/). It stores links in a **PostgreSQL** database ([Neon](https://neon.tech), free).
- **UI**: a simple [React](https://react.dev/) page (Vite + TypeScript) to view, add, edit and delete links.
- **Hosting**: one free [Render](https://render.com) web service. The backend also serves the UI, so everything is at **one URL**.
- **AI analysis**: transcripts from [TranscriptAPI.com](https://transcriptapi.com), summaries by Google Gemini (`gemini-3.5-flash-lite`).

```
 iPhone Share Extension ──┐                                         ┌──►  Neon PostgreSQL
                          ├──►  Render web service (FastAPI)  ──────┼──►  TranscriptAPI.com (transcript)
 Browser (React UI) ──────┘     https://links-app-xxxx.onrender.com └──►  Google Gemini (summary)
```

What happens when you share a YouTube video:

1. The iPhone (or the web page) sends the URL to `POST /api/links`.
2. The server saves the link, downloads the video's transcript from TranscriptAPI.com (~1 s),
   then sends it to Gemini with your prompts (~5 s).
3. Gemini's answers are saved and sent back in the same response (about **7–15 seconds** in total).
   Other links (not YouTube) are just saved, as before.

## Folder structure

```
links-app/
├── backend/
│   ├── app/
│   │   ├── main.py       # FastAPI app: CORS, /health, serves the built UI
│   │   ├── routes.py     # /api/links and /api/prompts endpoints
│   │   ├── analysis.py   # YouTube link -> transcript -> Gemini -> saved in the database
│   │   ├── transcript.py # calls TranscriptAPI.com
│   │   ├── gemini.py     # calls Google Gemini (and the default instructions sent to it)
│   │   ├── youtube.py    # recognises YouTube video URLs
│   │   ├── auth.py       # X-API-Key check
│   │   ├── models.py     # database tables "links", "link_analyses", "prompts" + the 3 default prompts
│   │   ├── schemas.py    # request/response formats + URL validation
│   │   ├── database.py   # database connection
│   │   └── config.py     # reads the environment variables (DATABASE_URL, API_KEY, TRANSCRIPT_API_KEY, …)
│   └── tests/            # automated tests (pytest)
├── frontend/             # React UI (src/components/* = UI pieces, src/api.ts = backend calls)
├── requirements.txt      # Python packages for the server
├── requirements-dev.txt  # + test packages
├── render.yaml           # Render "Blueprint": how to build and start the app
├── .python-version       # Python version used by Render (3.12)
└── .node-version         # Node.js version used by Render to build the UI (24)
```

## The API

Every `/api/...` call needs the header `X-API-Key: <your API key>`; without it (or with a wrong key) you get **401**.

| Method | Path | Body | Result |
|---|---|---|---|
| GET | `/health` (no key needed) | | `{"status":"ok"}` — also used to wake up the server |
| GET | `/api/links` | | list of links, newest first |
| POST | `/api/links` | `{"url": "https://…", "title": "optional"}` | **201** + the new link, with its analysis for YouTube videos. **200** + the existing link if this YouTube video is already saved (see below). **422** if the URL is not http/https |
| GET | `/api/links/{id}` | | the link (**404** if not found) |
| PUT | `/api/links/{id}` | `{"url"?: "…", "title"?: "…"}` (only the fields you send change) | the updated link (changing the URL clears the old analysis) |
| DELETE | `/api/links/{id}` | | **204** (no content) |
| POST | `/api/links/{id}/analyze` | | runs the analysis again with the current prompts → the link (**400** if not a YouTube video) |
| GET | `/api/links/{id}/transcript` | | the saved transcript `{video_id, language, video_title, text, fetched_at}` (**404** if none). Not shown in the UI; kept out of the link JSON because it can be long |
| GET | `/api/prompts` | | the prompts, in order |
| POST | `/api/prompts` | `{"title": "…", "instruction": "…", "position"?: 4, "enabled"?: true}` | **201** + the new prompt (added at the end if no position) |
| PUT | `/api/prompts/{id}` | any of `title`, `instruction`, `position`, `enabled` | the updated prompt |
| DELETE | `/api/prompts/{id}` | | **204** |

A link looks like this:

```json
{
  "id": 1,
  "url": "https://www.youtube.com/watch?v=9hE5-98ZeCg",
  "title": "Building with Gemini 2.0: Multimodal live streaming",
  "created_at": "2026-12-04T21:30:00Z",
  "updated_at": "2026-12-04T21:30:00Z",
  "analysis_status": "done",
  "analysis_error": null,
  "analysis": {
    "model": "gemini-3.5-flash-lite",
    "generated_at": "2026-12-04T21:30:07Z",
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
- `content` is **Markdown** (short paragraphs or bullet lists), written in the language of the video.
- If you don't give a title, the YouTube video title is used.
- **Same video shared twice**: `youtu.be/ID`, `watch?v=ID&t=42`, `/shorts/ID`, `m.youtube.com/…` are recognised as the same video.
  The server answers at once (no new transcript or Gemini call) with the link already saved and its analysis, instead of creating a duplicate.
  If that saved link has no analysis yet or an error, it is analysed again. To redo a good analysis (e.g. after editing prompts), use **Re-analyze**.
- **Transcripts are saved** in the database (table `video_transcripts`, one per video) the first time they are downloaded.
  **Re-analyze** reuses the saved transcript: only Gemini is asked again, so no TranscriptAPI credit is used.

A prompt looks like this: `{"id": 1, "title": "Summary", "instruction": "Summarize the video in…", "position": 1, "enabled": true}`

Interactive API docs are available at `/docs` (click **Authorize** and paste your API key to try the endpoints).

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

### Step 2 — Choose an API key

The API key is like a password that the UI and the iPhone app send with every request. Make a long random one, for example in the macOS Terminal:

```bash
openssl rand -hex 32
```

Copy the result. This is your **`API_KEY`**. You will need it in Render, in the web UI and in the iOS Share Extension.

### Step 2b — Get the two AI keys

**TranscriptAPI key** (gets the YouTube transcripts):

1. Go to <https://transcriptapi.com> and sign up (new accounts get free credits; 1 video = 1 credit).
2. Open <https://transcriptapi.com/dashboard/api-keys> and create a key. Copy it.
   This is your **`TRANSCRIPT_API_KEY`**. When the free credits run out, pick a plan on <https://transcriptapi.com/billing>.

**Google Gemini key** (writes the summaries):

1. Go to <https://aistudio.google.com/apikey> and sign in with a Google account.
2. Click **Create API key** and copy it. This is your **`GEMINI_API_KEY`**.

Keep both keys secret: never put them in the code or on GitHub, only in Render (next steps).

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
   - `API_KEY` → paste your API key (Step 2)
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
- Environment variables: `DATABASE_URL`, `API_KEY`, `TRANSCRIPT_API_KEY`, `GEMINI_API_KEY` (as above),
  and optionally `GEMINI_MODEL` = `gemini-3.5-flash-lite`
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

### Step 5 — Open the UI

Open `https://links-app-xxxx.onrender.com` in your browser. Enter your API key once (it is remembered in this browser). You can now add, edit, delete and click on links.

When you add a YouTube link, wait ~10 seconds: the link then appears with its **AI analysis** (click it to open or close it).
If something went wrong, the reason is shown next to the link; press **Re-analyze** to try again.

### Step 5b — Customise the prompts

Click **Prompts** at the top of the page. Each prompt becomes one section of every analysis
(by default: *Summary*, *Main insights*, *Conclusion*). You can:

- **Add** a prompt: give it a section title (e.g. *Key quotes*) and an instruction for Gemini
  (e.g. *List the 3 most memorable quotes of the video, word for word.*).
- **Edit** the title or the instruction of a prompt.
- **Reorder** prompts with ↑ / ↓ (sections appear in this order).
- **Disable** a prompt (untick *Enabled*) to skip it without deleting it, or **Delete** it.

Changes apply to the next links you add. For an older link, press **Re-analyze** to redo it with the current prompts.
Gemini always answers in the language of the video, in Markdown (short paragraphs or bullet lists).

### Step 6 — Test with curl (optional)

In the Terminal (replace the URL and key):

```bash
APP=https://links-app-xxxx.onrender.com
KEY=your-api-key

curl $APP/health                                            # {"status":"ok"}
curl -H "X-API-Key: $KEY" $APP/api/links                    # list
curl -X POST -H "X-API-Key: $KEY" -H "Content-Type: application/json" \
     -d '{"url":"https://www.youtube.com/watch?v=dQw4w9WgXcQ","title":"Test"}' $APP/api/links   # create
curl -X PUT -H "X-API-Key: $KEY" -H "Content-Type: application/json" \
     -d '{"title":"New title"}' $APP/api/links/1            # update
curl -X DELETE -H "X-API-Key: $KEY" -i $APP/api/links/1     # delete -> 204
curl -i $APP/api/links                                      # no key -> 401
```

### Step 7 — Connect the iPhone Share Extension

Give the extension your app URL (`https://links-app-xxxx.onrender.com`) and the API key. When you share a video, it calls `POST /api/links` and the link appears in the UI.
For a YouTube video the answer already contains the analysis; it takes about 7–15 s (plus up to a minute if the server was asleep), so the extension should wait up to 90 s for the answer.

---

## Good to know about the free tier

- **The server sleeps.** On Render's free plan the service goes to sleep after **~15 minutes without requests**. The next request wakes it up, which takes about **30–60 seconds** (cold start). After that it is fast again. The UI shows "Loading…" during that time; the Share Extension should call `GET /health` first and wait for it.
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

export API_KEY=dev-key
export TRANSCRIPT_API_KEY=your-transcriptapi-key   # optional: without it, YouTube links get an "error" analysis
export GEMINI_API_KEY=your-gemini-key              # optional, same
uvicorn app.main:app --app-dir backend --reload
```

(Tip: instead of typing the keys, you can put the two `export …` lines in a file outside the project, e.g.
`~/.config/video-insights/.env`, and run `set -a; source ~/.config/video-insights/.env; set +a` before `uvicorn`.)

Open <http://localhost:8000> (UI, key `dev-key`) or <http://localhost:8000/docs> (API docs).

Run the automated tests (they never call TranscriptAPI or Gemini: those calls are replaced by fakes, so no key or credit is needed):

```bash
cd backend && python -m pytest
```

To work on the UI with live reload, keep the backend running and in a second terminal run `npm run dev --prefix frontend`, then open <http://localhost:5173> (API calls are forwarded to port 8000).

## Troubleshooting

| Problem | What to check |
|---|---|
| UI says the key was rejected / curl returns 401 | The key you typed must exactly match `API_KEY` in Render → Environment. If `API_KEY` is not set, every request is refused. |
| 422 when adding a link | The URL must start with `http://` or `https://`. |
| First request is very slow | Normal on the free plan: the server was asleep (see above). |
| Deploy fails with a database error | Check `DATABASE_URL` is the full Neon string (starting with `postgresql://` and ending with `?sslmode=require`). |
| Page shows `{"message": "Links API is running. UI not built yet…"}` | The UI build step did not run; check the Build Command in Render. |
| Analysis error *TRANSCRIPT_API_KEY / GEMINI_API_KEY is not set* | Add the key in Render → Environment (see Step 4), then **Re-analyze**. |
| *TranscriptAPI rejected the API key* / *Gemini rejected the API key* | The key was mistyped or revoked: copy it again from the dashboard (Step 2b). |
| *TranscriptAPI: no credits left* | Buy credits or a plan on <https://transcriptapi.com/billing>. |
| *This video has no captions* / *age-restricted* / *private* | YouTube gives no transcript for this video, so it cannot be analysed. |
| *rate limit* / *quota* / *temporarily unavailable* | Too many requests for now: wait a minute and press **Re-analyze**. |
| *Gemini model '…' was not found* | Check `GEMINI_MODEL` in `render.yaml` (default `gemini-3.5-flash-lite`). |
| Analysis says *No enabled prompts* | Enable or add at least one prompt on the **Prompts** page. |
| On a company network, local runs fail with *Could not reach TranscriptAPI (ConnectError)* | The network inspects HTTPS. Export your Mac's certificates: `security find-certificate -a -p /Library/Keychains/System.keychain /System/Library/Keychains/SystemRootCertificates.keychain > /tmp/ca.pem` and run with `export SSL_CERT_FILE=/tmp/ca.pem`. Not needed on Render. |

## Building a modern UI later

The backend and the UI are independent: the UI only talks to the API through `frontend/src/api.ts`. You can restyle or replace the components in `frontend/src/components/` (or add a UI library such as Tailwind or shadcn/ui) without touching the backend. To host a UI elsewhere, build it with `VITE_API_BASE_URL=https://links-app-xxxx.onrender.com` — CORS is already enabled.
