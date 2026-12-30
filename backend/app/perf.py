"""Lightweight in-memory performance telemetry & runtime diagnostics for Admin → Performance.

Zero database writes, bounded memory (ring buffer), thread-safe. Measures:
- HTTP request latency (total ms, p50 / p95 / max), status, and response size per route template.
- Per-request SQLAlchemy query count and cumulative SQL duration via `contextvars` + engine hooks.
- Live runtime snapshot: DB ping RTT (Neon latency), connection pool utilization, process RSS memory,
  active SSE subscribers, and automated bottleneck hints.
"""
from collections import deque
from contextvars import ContextVar
from dataclasses import dataclass
from datetime import datetime, timezone
import platform
import resource
import sys
import threading
import time
from typing import Any, Deque, Dict, List, Optional, Tuple

from sqlalchemy import event, func, select, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from . import events
from .models import DocumentAnalysis, Link, Project, User, VideoAnalysis, WebAnalysis

MAX_SAMPLES = 500
MAX_SLOW_REQUESTS = 40
SLOW_THRESHOLD_MS = 500.0
_STARTED_AT = time.monotonic()


@dataclass
class _ActiveRequest:
    sql_count: int = 0
    sql_ms: float = 0.0


@dataclass(frozen=True)
class _Sample:
    ts: str
    method: str
    route: str
    status: int
    total_ms: float
    sql_count: int
    sql_ms: float
    response_bytes: int


_current_request: ContextVar[Optional[_ActiveRequest]] = ContextVar("brief4you_perf_req", default=None)
_lock = threading.Lock()
_samples: Deque[_Sample] = deque(maxlen=MAX_SAMPLES)
_slow_requests: Deque[_Sample] = deque(maxlen=MAX_SLOW_REQUESTS)
_hooked_engines: set[int] = set()


def install_sqlalchemy_hooks(engine: Engine) -> None:
    """Attach cursor timing listeners to `engine` once (idempotent)."""
    key = id(engine)
    with _lock:
        if key in _hooked_engines:
            return
        _hooked_engines.add(key)

    @event.listens_for(engine, "before_cursor_execute")
    def _before_cursor_execute(_conn, _cursor, _statement, _parameters, context, _executemany):
        context._perf_start = time.perf_counter()

    @event.listens_for(engine, "after_cursor_execute")
    def _after_cursor_execute(_conn, _cursor, _statement, _parameters, context, _executemany):
        req = _current_request.get()
        if req is None:
            return
        started = getattr(context, "_perf_start", None)
        elapsed_ms = (time.perf_counter() - started) * 1000.0 if started is not None else 0.0
        req.sql_count += 1
        req.sql_ms += elapsed_ms


def begin_request():
    """Start tracking SQL queries for the current request; returns (ActiveRequest, ContextVar token)."""
    active = _ActiveRequest()
    token = _current_request.set(active)
    return active, token


def end_request(token) -> None:
    _current_request.reset(token)


def record_sample(
    *,
    method: str,
    route: str,
    status: int,
    total_ms: float,
    sql_count: int,
    sql_ms: float,
    response_bytes: int,
) -> None:
    sample = _Sample(
        ts=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        method=method.upper(),
        route=route,
        status=status,
        total_ms=round(total_ms, 2),
        sql_count=sql_count,
        sql_ms=round(sql_ms, 2),
        response_bytes=max(0, int(response_bytes)),
    )
    with _lock:
        _samples.append(sample)
        if total_ms >= SLOW_THRESHOLD_MS:
            _slow_requests.append(sample)


def reset() -> None:
    with _lock:
        _samples.clear()
        _slow_requests.clear()


def _percentile(values: List[float], pct: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    idx = min(len(ordered) - 1, max(0, int(round((pct / 100.0) * (len(ordered) - 1)))))
    return round(ordered[idx], 2)


def _process_rss_mb() -> float:
    rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    # macOS reports ru_maxrss in bytes; Linux reports kilobytes.
    if sys.platform == "darwin":
        return round(rss / (1024.0 * 1024.0), 1)
    return round(rss / 1024.0, 1)


def _pool_stats(engine: Engine) -> Dict[str, Any]:
    pool = engine.pool
    out: Dict[str, Any] = {"type": type(pool).__name__}
    for attr, key in (("size", "size"), ("checkedin", "checked_in"), ("checkedout", "checked_out"), ("overflow", "overflow")):
        fn = getattr(pool, attr, None)
        if callable(fn):
            try:
                out[key] = int(fn())
            except Exception:
                pass
    return out


def run_db_probe(db: Session, pings: int = 5) -> Dict[str, Any]:
    """Measure live DB round-trip latency (SELECT 1 x N) and table counts."""
    rtts: List[float] = []
    for _ in range(max(1, min(pings, 10))):
        t0 = time.perf_counter()
        db.execute(text("SELECT 1")).scalar()
        rtts.append(round((time.perf_counter() - t0) * 1000.0, 2))

    t_counts = time.perf_counter()
    counts = {
        "users": int(db.scalar(select(func.count()).select_from(User)) or 0),
        "links": int(db.scalar(select(func.count()).select_from(Link)) or 0),
        "projects": int(db.scalar(select(func.count()).select_from(Project)) or 0),
        "video_analyses": int(db.scalar(select(func.count()).select_from(VideoAnalysis)) or 0),
        "web_analyses": int(db.scalar(select(func.count()).select_from(WebAnalysis)) or 0),
        "document_analyses": int(db.scalar(select(func.count()).select_from(DocumentAnalysis)) or 0),
    }
    counts_ms = round((time.perf_counter() - t_counts) * 1000.0, 2)

    return {
        "pings": len(rtts),
        "min_ms": min(rtts),
        "avg_ms": round(sum(rtts) / len(rtts), 2),
        "max_ms": max(rtts),
        "counts_ms": counts_ms,
        "table_counts": counts,
    }


def build_snapshot(db: Session) -> Dict[str, Any]:
    """Return full Admin → Performance diagnostics payload."""
    engine = db.get_bind()
    probe = run_db_probe(db, pings=3)

    with _lock:
        samples = list(_samples)
        slow = list(_slow_requests)

    grouped: Dict[Tuple[str, str], List[_Sample]] = {}
    for s in samples:
        grouped.setdefault((s.method, s.route), []).append(s)

    endpoints: List[Dict[str, Any]] = []
    for (method, route), items in grouped.items():
        totals = [i.total_ms for i in items]
        sql_counts = [i.sql_count for i in items]
        sql_times = [i.sql_ms for i in items]
        sizes = [i.response_bytes for i in items]
        endpoints.append({
            "method": method,
            "route": route,
            "count": len(items),
            "avg_ms": round(sum(totals) / len(totals), 1),
            "p50_ms": _percentile(totals, 50),
            "p95_ms": _percentile(totals, 95),
            "max_ms": round(max(totals), 1),
            "avg_sql_count": round(sum(sql_counts) / len(sql_counts), 1),
            "max_sql_count": max(sql_counts),
            "avg_sql_ms": round(sum(sql_times) / len(sql_times), 1),
            "avg_bytes": int(round(sum(sizes) / len(sizes))),
        })
    endpoints.sort(key=lambda e: (-e["p95_ms"], -e["count"]))

    all_totals = [s.total_ms for s in samples]
    all_sql_counts = [s.sql_count for s in samples]
    all_sql_ms = [s.sql_ms for s in samples]
    rss_mb = _process_rss_mb()

    hints: List[Dict[str, str]] = []
    if probe["avg_ms"] >= 40.0:
        hints.append({
            "severity": "warn",
            "area": "neon_network",
            "en": f"High DB ping ({probe['avg_ms']} ms avg). Check that Render and Neon are in the same cloud region.",
            "fr": f"Latence DB élevée ({probe['avg_ms']} ms en moy.). Vérifiez que Render et Neon sont dans la même région.",
        })
    high_sql = [e for e in endpoints if e["avg_sql_count"] >= 12]
    if high_sql:
        top = high_sql[0]
        hints.append({
            "severity": "warn",
            "area": "sql_n_plus_1",
            "en": f"{top['method']} {top['route']} runs {top['avg_sql_count']} SQL queries/req on average (possible N+1).",
            "fr": f"{top['method']} {top['route']} exécute {top['avg_sql_count']} requêtes SQL/appel en moyenne (N+1 probable).",
        })
    heavy_payload = [e for e in endpoints if e["avg_bytes"] >= 250_000]
    if heavy_payload:
        top = heavy_payload[0]
        kb = round(top["avg_bytes"] / 1024.0)
        hints.append({
            "severity": "warn",
            "area": "payload_size",
            "en": f"{top['method']} {top['route']} returns ~{kb} KB/req on average. Consider slimming the list payload.",
            "fr": f"{top['method']} {top['route']} renvoie ~{kb} Ko/appel en moyenne. Envisagez d'alléger la réponse.",
        })
    if rss_mb >= 380.0:
        hints.append({
            "severity": "warn",
            "area": "render_memory",
            "en": f"Process memory is {rss_mb} MB (close to Render Free 512 MB limit).",
            "fr": f"Mémoire du processus à {rss_mb} Mo (proche de la limite de 512 Mo du plan Free Render).",
        })
    if not hints:
        hints.append({
            "severity": "ok",
            "area": "healthy",
            "en": "No obvious DB ping, N+1, payload, or memory bottleneck detected in recent traffic.",
            "fr": "Aucun goulot évident (latence DB, N+1, taille de réponse ou mémoire) détecté récemment.",
        })

    return {
        "process": {
            "uptime_seconds": int(time.monotonic() - _STARTED_AT),
            "rss_mb": rss_mb,
            "python_version": platform.python_version(),
            "db_dialect": engine.dialect.name if isinstance(engine, Engine) else str(type(engine).__name__),
            "db_pool": _pool_stats(engine) if isinstance(engine, Engine) else {},
            "sse_subscribers": events.subscriber_count(),
        },
        "db_probe": probe,
        "summary": {
            "sample_count": len(samples),
            "max_samples": MAX_SAMPLES,
            "slow_threshold_ms": SLOW_THRESHOLD_MS,
            "slow_count": len(slow),
            "avg_ms": round(sum(all_totals) / len(all_totals), 1) if all_totals else 0.0,
            "p50_ms": _percentile(all_totals, 50),
            "p95_ms": _percentile(all_totals, 95),
            "avg_sql_count": round(sum(all_sql_counts) / len(all_sql_counts), 1) if all_sql_counts else 0.0,
            "avg_sql_ms": round(sum(all_sql_ms) / len(all_sql_ms), 1) if all_sql_ms else 0.0,
        },
        "hints": hints,
        "endpoints": endpoints,
        "slow_requests": [
            {
                "ts": s.ts,
                "method": s.method,
                "route": s.route,
                "status": s.status,
                "total_ms": s.total_ms,
                "sql_count": s.sql_count,
                "sql_ms": s.sql_ms,
                "response_bytes": s.response_bytes,
            }
            for s in reversed(slow[-30:])
        ],
    }
