# Links App

A small app that stores the links (e.g. YouTube URLs) you share from your iPhone.

- **Backend**: Python + [FastAPI](https://fastapi.tiangolo.com/). It stores links in a **PostgreSQL** database ([Neon](https://neon.tech), free).
- **UI**: a simple [React](https://react.dev/) page (Vite + TypeScript) to view, add, edit and delete links.
- **Hosting**: one free [Render](https://render.com) web service. The backend also serves the UI, so everything is at **one URL**.

```
 iPhone Share Extension ──┐
                          ├──►  Render web service (FastAPI)  ──►  Neon PostgreSQL
 Browser (React UI) ──────┘     https://links-app-xxxx.onrender.com
```

## Folder structure

```
links-app/
├── backend/
│   ├── app/
│   │   ├── main.py       # FastAPI app: CORS, /health, serves the built UI
│   │   ├── routes.py     # /api/links endpoints (CRUD)
│   │   ├── auth.py       # X-API-Key check
│   │   ├── models.py     # database table "links"
│   │   ├── schemas.py    # request/response formats + URL validation
│   │   ├── database.py   # database connection
│   │   └── config.py     # reads DATABASE_URL and API_KEY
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
| POST | `/api/links` | `{"url": "https://…", "title": "optional"}` | **201** + the new link (**422** if the URL is not http/https) |
| GET | `/api/links/{id}` | | the link (**404** if not found) |
| PUT | `/api/links/{id}` | `{"url"?: "…", "title"?: "…"}` (only the fields you send change) | the updated link |
| DELETE | `/api/links/{id}` | | **204** (no content) |

A link looks like this:

```json
{"id": 1, "url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "title": null,
 "created_at": "2026-12-04T21:30:00Z", "updated_at": "2026-12-04T21:30:00Z"}
```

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
3. Render reads `render.yaml` and shows one service, `links-app` (plan *Free*). It asks for two values:
   - `DATABASE_URL` → paste the Neon connection string (Step 1)
   - `API_KEY` → paste your API key (Step 2)
4. Click **Apply** / **Deploy Blueprint**. The first build takes a few minutes (it installs Python packages and builds the UI). Wait until the service shows **Live**.
5. Your app URL is shown at the top of the service page, e.g. `https://links-app-xxxx.onrender.com`.

<details>
<summary>Alternative: create the service by hand (without Blueprint)</summary>

**New +** → **Web Service** → choose the repository, then:

- Language / Runtime: **Python 3**
- Build Command: `pip install -r requirements.txt && npm ci --prefix frontend && npm run build --prefix frontend`
- Start Command: `uvicorn app.main:app --app-dir backend --host 0.0.0.0 --port $PORT`
- Instance type: **Free**
- Environment variables: `DATABASE_URL` and `API_KEY` (as above)
- Advanced → Health Check Path: `/health`
</details>

To change a value later: Render → your service → **Environment** → edit → **Save, rebuild, and deploy**.

### Step 5 — Open the UI

Open `https://links-app-xxxx.onrender.com` in your browser. Enter your API key once (it is remembered in this browser). You can now add, edit, delete and click on links.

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
uvicorn app.main:app --app-dir backend --reload
```

Open <http://localhost:8000> (UI, key `dev-key`) or <http://localhost:8000/docs> (API docs).

Run the automated tests:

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

## Building a modern UI later

The backend and the UI are independent: the UI only talks to the API through `frontend/src/api.ts`. You can restyle or replace the components in `frontend/src/components/` (or add a UI library such as Tailwind or shadcn/ui) without touching the backend. To host a UI elsewhere, build it with `VITE_API_BASE_URL=https://links-app-xxxx.onrender.com` — CORS is already enabled.
