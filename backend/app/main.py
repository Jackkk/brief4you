import logging
import re
import time
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import inspect

from .database import Base, SessionLocal, engine
from .auth_routes import public_router
from .migrations import (add_link_columns, add_podcast_columns, add_project_columns, add_rss_columns,
                         add_schedule_columns, add_source_text_columns, add_transcript_columns, add_user_columns,
                         copy_legacy_analyses)
from . import (
    admin_routes,
    chat_routes,
    document_routes,
    events,
    feed_routes,
    perf,
    player_routes,
    podcast_queue,
    podcast_routes,
    podcast_worker,
    rss_routes,
    scheduler,
    share_routes,
    stats_routes,
    text_routes,
    text_service,
)
from .models import DEFAULT_PROMPTS, Prompt
from .podcast_messages import ApiError
from .routes import prompts_router, router
from .version import get_version_info

# Built React UI (created by `npm run build` in ../web).
FRONTEND_DIST = Path(__file__).resolve().parents[2] / "web" / "dist"


@asynccontextmanager
async def lifespan(_app: FastAPI):
    first_start = not inspect(engine).has_table("prompts")
    Base.metadata.create_all(bind=engine)  # creates the missing tables (never changes existing ones)
    add_link_columns()
    add_podcast_columns()
    add_transcript_columns()
    add_source_text_columns()
    add_user_columns()
    add_project_columns()
    add_rss_columns()
    add_schedule_columns()
    copy_legacy_analyses()
    if first_start:
        # Only the very first time: if you later delete all prompts, they are not re-created.
        with SessionLocal() as db:
            db.add_all(Prompt(position=i, **p) for i, p in enumerate(DEFAULT_PROMPTS, start=1))
            db.commit()
    with SessionLocal() as db:
        text_service.seed_if_missing(db)
    podcast_worker.recover()  # jobs cut by a restart become "interrupted"; queued ones start again
    podcast_worker.start()
    scheduler.start()
    yield
    scheduler.shutdown()
    podcast_worker.shutdown()


class _HideAudioSignatures(logging.Filter):
    """Signed audio links are secrets: never write their signature in the access log."""

    def filter(self, record: logging.LogRecord) -> bool:
        if isinstance(record.args, tuple) and len(record.args) >= 3 and isinstance(record.args[2], str):
            args = list(record.args)
            args[2] = re.sub(r"sig=[^&\s]+", "sig=***", args[2])
            record.args = tuple(args)
        return True


logging.getLogger("uvicorn.access").addFilter(_HideAudioSignatures())

app = FastAPI(title="Brief4you API", version=get_version_info()["version"], lifespan=lifespan)
perf.install_sqlalchemy_hooks(engine)


@app.middleware("http")
async def _perf_middleware(request: Request, call_next):
    path = request.url.path
    # Skip long-lived SSE stream, static assets, and performance self-inspection endpoints.
    if not path.startswith("/api/") or path == "/api/events" or path.startswith("/api/admin/performance"):
        return await call_next(request)
    active, token = perf.begin_request()
    started = time.perf_counter()
    try:
        response = await call_next(request)
    finally:
        elapsed_ms = (time.perf_counter() - started) * 1000.0
        perf.end_request(token)
    route_obj = request.scope.get("route")
    route_pattern = getattr(route_obj, "path", None) or path
    raw_len = response.headers.get("content-length")
    try:
        resp_bytes = int(raw_len) if raw_len is not None else 0
    except ValueError:
        resp_bytes = 0
    perf.record_sample(
        method=request.method,
        route=route_pattern,
        status=response.status_code,
        total_ms=elapsed_ms,
        sql_count=active.sql_count,
        sql_ms=active.sql_ms,
        response_bytes=resp_bytes,
    )
    response.headers["X-Response-Time-Ms"] = f"{elapsed_ms:.1f}"
    response.headers["X-SQL-Count"] = str(active.sql_count)
    return response


@app.exception_handler(ApiError)
def api_error_handler(_request: Request, exc: ApiError):
    return JSONResponse(status_code=exc.status_code, content=exc.body())


app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health", tags=["health"])
def health():
    info = get_version_info()
    return {"status": "ok", "version": info["version"], "commit": info["commit"]}


@app.get("/api/version", tags=["health"])
def version():
    """Which code is running (no sign-in needed): compare `commit` with GitHub and `git rev-parse HEAD`."""
    return get_version_info()


app.include_router(public_router)
app.include_router(router)
app.include_router(events.router)
app.include_router(prompts_router)
app.include_router(chat_routes.router)
app.include_router(document_routes.router)
app.include_router(rss_routes.router)
app.include_router(rss_routes.public_router)
app.include_router(feed_routes.router)
app.include_router(podcast_routes.router)
app.include_router(podcast_queue.router)
app.include_router(podcast_routes.admin_router)
app.include_router(podcast_routes.public_router)
app.include_router(player_routes.router)
app.include_router(player_routes.admin_router)
app.include_router(admin_routes.router)
app.include_router(admin_routes.owner_router)
app.include_router(text_routes.public_router)
app.include_router(text_routes.admin_router)
app.include_router(share_routes.router)
app.include_router(stats_routes.router)
app.include_router(share_routes.public_router)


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
        return {"message": "Brief4you API is running. UI not built yet - see README. API docs at /docs"}
