from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import inspect, select, text, update

from .database import Base, SessionLocal, engine
from .models import DEFAULT_PROMPTS, Link, Prompt
from .routes import router
from .youtube import youtube_video_id

# Built React UI (created by `npm run build` in ../frontend).
FRONTEND_DIST = Path(__file__).resolve().parents[2] / "frontend" / "dist"


def add_video_id_column() -> None:
    """Small migration: databases created before this column existed (create_all never adds columns)."""
    columns = {c["name"] for c in inspect(engine).get_columns("links")}
    with engine.begin() as conn:
        if "video_id" not in columns:
            conn.execute(text("ALTER TABLE links ADD COLUMN video_id VARCHAR(20)"))
        conn.execute(text("CREATE INDEX IF NOT EXISTS ix_links_video_id ON links (video_id)"))
        # Backfill: compute the id of every YouTube link that doesn't have one yet.
        for link_id, url in conn.execute(select(Link.id, Link.url).where(Link.video_id.is_(None))).all():
            video_id = youtube_video_id(url)
            if video_id:
                conn.execute(update(Link).where(Link.id == link_id).values(video_id=video_id))


@asynccontextmanager
async def lifespan(_app: FastAPI):
    first_start = not inspect(engine).has_table("prompts")
    Base.metadata.create_all(bind=engine)  # creates the missing tables (links, link_analyses, prompts)
    add_video_id_column()
    if first_start:
        # Only the very first time: if you later delete all prompts, they are not re-created.
        with SessionLocal() as db:
            db.add_all(Prompt(position=i, **p) for i, p in enumerate(DEFAULT_PROMPTS, start=1))
            db.commit()
    yield


app = FastAPI(title="Links API", version="1.0.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health", tags=["health"])
def health():
    return {"status": "ok"}


app.include_router(router)


if FRONTEND_DIST.is_dir():
    assets_dir = FRONTEND_DIST / "assets"
    if assets_dir.is_dir():
        app.mount("/assets", StaticFiles(directory=assets_dir), name="assets")

    @app.get("/{full_path:path}", include_in_schema=False)
    def serve_ui(full_path: str):
        if full_path == "api" or full_path.startswith("api/"):
            raise HTTPException(status_code=404, detail="Not Found")
        candidate = (FRONTEND_DIST / full_path).resolve()
        if full_path and candidate.is_file() and FRONTEND_DIST in candidate.parents:
            return FileResponse(candidate)
        return FileResponse(FRONTEND_DIST / "index.html")

else:

    @app.get("/", include_in_schema=False)
    def root():
        return {"message": "Links API is running. UI not built yet - see README. API docs at /docs"}
