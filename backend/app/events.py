"""Thread-safe in-memory Server-Sent Events (SSE) hub for live cross-client refresh.

Design rules:
- Single Uvicorn process (Render free tier): in-memory per-user subscriber queues cost zero DB
  queries while clients wait.
- Thread-safe: FastAPI sync routes, `podcast_worker.py`, and `scheduler.py` all run in worker or
  background threads; `notify()` dispatches into each subscriber's asyncio loop via
  `loop.call_soon_threadsafe(...)`.
- No held DB connections: `GET /api/events` validates the Bearer token inside a short-lived
  `with SessionLocal() as db:` block, extracts `user_id`, closes the session, and only then
  starts the `StreamingResponse`.
"""
import asyncio
import json
import threading
from typing import AsyncIterator, Dict, Iterable, Set, Tuple

from fastapi import APIRouter, Request
from fastapi.responses import StreamingResponse

from .auth import TOKEN_PREFIX, _user_from_app_token, unauthorized
from .database import SessionLocal

VALID_DOMAINS = frozenset({"links", "projects", "rss", "podcasts", "queue", "messages", "me", "texts"})
HEARTBEAT_SECONDS = 25.0
MAX_QUEUED_EVENTS = 64

_Subscriber = Tuple[asyncio.AbstractEventLoop, "asyncio.Queue[str]"]
_lock = threading.Lock()
_subscribers: Dict[int, Set[_Subscriber]] = {}


def subscriber_count() -> int:
    """Total number of currently connected SSE clients across all users."""
    with _lock:
        return sum(len(subs) for subs in _subscribers.values())


def _enqueue(q: "asyncio.Queue[str]", payload: str) -> None:
    try:
        q.put_nowait(payload)
    except asyncio.QueueFull:
        # Drop oldest unread event so the newest change signal is never lost.
        try:
            q.get_nowait()
        except asyncio.QueueEmpty:
            pass
        try:
            q.put_nowait(payload)
        except asyncio.QueueFull:
            pass


def notify(user_id: int, *domains: str) -> None:
    """Broadcast a domain-change hint to all connected SSE clients for `user_id`."""
    if not user_id or not domains:
        return
    clean = sorted({d for d in domains if d in VALID_DOMAINS})
    if not clean:
        return
    with _lock:
        targets = list(_subscribers.get(user_id, ()))
    if not targets:
        return
    payload = json.dumps({"domains": clean}, separators=(",", ":"))
    for loop, q in targets:
        if not loop.is_closed():
            try:
                loop.call_soon_threadsafe(_enqueue, q, payload)
            except RuntimeError:
                pass


def notify_many(user_id: int, domains: Iterable[str]) -> None:
    notify(user_id, *domains)


def notify_all(*domains: str) -> None:
    """Broadcast a global domain-change hint (e.g. 'texts') to all connected SSE clients."""
    if not domains:
        return
    clean = sorted({d for d in domains if d in VALID_DOMAINS})
    if not clean:
        return
    with _lock:
        targets = [sub for subs in _subscribers.values() for sub in subs]
    if not targets:
        return
    payload = json.dumps({"domains": clean}, separators=(",", ":"))
    for loop, q in targets:
        if not loop.is_closed():
            try:
                loop.call_soon_threadsafe(_enqueue, q, payload)
            except RuntimeError:
                pass


async def subscribe(user_id: int, is_disconnected=None) -> AsyncIterator[str]:
    """Yield SSE frames (`connected`, `change`, and `: ping` heartbeats) for `user_id`."""
    loop = asyncio.get_running_loop()
    q: "asyncio.Queue[str]" = asyncio.Queue(maxsize=MAX_QUEUED_EVENTS)
    entry: _Subscriber = (loop, q)
    with _lock:
        _subscribers.setdefault(user_id, set()).add(entry)
    try:
        yield 'event: connected\ndata: {"ok":true}\n\n'
        while True:
            if is_disconnected is not None and await is_disconnected():
                break
            try:
                payload = await asyncio.wait_for(q.get(), timeout=HEARTBEAT_SECONDS)
                yield f"event: change\ndata: {payload}\n\n"
            except asyncio.TimeoutError:
                if is_disconnected is not None and await is_disconnected():
                    break
                yield ": ping\n\n"
    finally:
        with _lock:
            subs = _subscribers.get(user_id)
            if subs is not None:
                subs.discard(entry)
                if not subs:
                    _subscribers.pop(user_id, None)


def _authenticate_stream_request(request: Request) -> int:
    """Validate Bearer token using a short-lived DB session and return `user_id`."""
    auth_header = request.headers.get("authorization") or ""
    parts = auth_header.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        raise unauthorized()
    token = parts[1].strip()
    if not token.startswith(TOKEN_PREFIX):
        raise unauthorized()
    with SessionLocal() as db:
        user = _user_from_app_token(db, token)
        return user.id


router = APIRouter(prefix="/api", tags=["events"])


@router.get("/events")
async def stream_events(request: Request):
    user_id = _authenticate_stream_request(request)
    return StreamingResponse(
        subscribe(user_id, is_disconnected=request.is_disconnected),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache, no-transform",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )
