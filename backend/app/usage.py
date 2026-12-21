"""Usage & cost metering plus dashboard aggregation (day / week / month / year).

All new metered provider calls write a row into `usage_events` starting from deployment.
Storage (R2/S3) cost is computed live from stored documents, podcasts, and chunks, and included in
the monthly and yearly views.
"""
import logging
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Literal, Optional, Tuple

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import admin_settings, pricing
from .config import get_podcast_monthly_budget_usd
from .models import Document, Podcast, PodcastChunk, UsageEvent, User, utcnow

logger = logging.getLogger("uvicorn.error")

Period = Literal["day", "week", "month", "year"]
PROVIDERS = ("gemini_llm", "gemini_tts", "fish_tts", "transcript_api", "s3_storage")
BYTES_PER_GB = 1024 ** 3


def compute_cost_micros(
    db: Session,
    provider: str,
    units_in: int = 0,
    units_out: int = 0,
) -> int:
    """Compute micro-dollar cost using owner-configured effective prices."""
    rates = admin_settings.get_effective_pricing(db)
    if provider == "gemini_llm":
        return (
            pricing.micros(max(0, units_in), rates["gemini_llm_input_per_m"])
            + pricing.micros(max(0, units_out), rates["gemini_llm_output_per_m"])
        )
    if provider == "gemini_tts":
        return (
            pricing.micros(max(0, units_in), rates["gemini_tts_input_per_m"])
            + pricing.micros(max(0, units_out), rates["gemini_tts_output_per_m"])
        )
    if provider == "fish_tts":
        return pricing.micros(max(0, units_in), rates["fish_tts_per_m_bytes"])
    if provider == "transcript_api":
        # 1 credit = units_in; USD -> micro-dollars
        return int(round(max(0, units_in) * rates["transcript_api_per_credit"] * pricing.MICROS))
    return 0


def record_usage(
    db: Session,
    *,
    user_id: Optional[str],
    feature: str,
    provider: str,
    model: Optional[str] = None,
    units_in: int = 0,
    units_out: int = 0,
    volume_items: int = 0,
    volume_pages: int = 0,
    volume_seconds: int = 0,
    cost_micros: Optional[int] = None,
    cached: bool = False,
) -> None:
    """Persist one UsageEvent row. Never raises so metering never breaks a user request."""
    try:
        if cached:
            micros_val = 0
        elif cost_micros is not None:
            micros_val = max(0, int(cost_micros))
        else:
            micros_val = compute_cost_micros(db, provider, units_in, units_out)
        db.add(UsageEvent(
            user_id=user_id,
            feature=feature,
            provider=provider,
            model=model,
            units_in=max(0, int(units_in)),
            units_out=max(0, int(units_out)),
            volume_items=max(0, int(volume_items)),
            volume_pages=max(0, int(volume_pages)),
            volume_seconds=max(0, int(volume_seconds)),
            cost_micros=micros_val,
            cached=cached,
        ))
        db.commit()
    except Exception:  # noqa: BLE001
        logger.warning("Failed to record usage event (%s/%s)", feature, provider, exc_info=True)
        try:
            db.rollback()
        except Exception:  # noqa: BLE001
            pass


def _as_utc(dt: datetime) -> datetime:
    return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt.astimezone(timezone.utc)


def _bucket_defs(period: Period, now: datetime) -> Tuple[datetime, List[Tuple[str, str]]]:
    """Return (start_utc, [(bucket_key, human_label), ...]) ordered oldest -> newest."""
    today = now.date()
    if period == "day":
        days = [today - timedelta(days=i) for i in range(13, -1, -1)]
        start = datetime(days[0].year, days[0].month, days[0].day, tzinfo=timezone.utc)
        return start, [(d.isoformat(), d.strftime("%b %d")) for d in days]
    if period == "week":
        monday = today - timedelta(days=today.weekday())
        weeks = [monday - timedelta(weeks=i) for i in range(11, -1, -1)]
        start = datetime(weeks[0].year, weeks[0].month, weeks[0].day, tzinfo=timezone.utc)
        return start, [(w.isoformat(), w.strftime("%b %d")) for w in weeks]
    if period == "month":
        months = []
        y, m = today.year, today.month
        for _ in range(12):
            months.append((y, m))
            m -= 1
            if m == 0:
                m = 12
                y -= 1
        months.reverse()
        start = datetime(months[0][0], months[0][1], 1, tzinfo=timezone.utc)
        return start, [(f"{yr:04d}-{mo:02d}", datetime(yr, mo, 1).strftime("%b %y")) for yr, mo in months]
    # year: last 5 years
    years = [today.year - i for i in range(4, -1, -1)]
    start = datetime(years[0], 1, 1, tzinfo=timezone.utc)
    return start, [(f"{yr:04d}", f"{yr:04d}") for yr in years]


def _event_bucket(dt: datetime, period: Period) -> str:
    d = _as_utc(dt).date()
    if period == "day":
        return d.isoformat()
    if period == "week":
        return (d - timedelta(days=d.weekday())).isoformat()
    if period == "month":
        return f"{d.year:04d}-{d.month:02d}"
    return f"{d.year:04d}"


def current_storage_bytes(db: Session) -> int:
    doc_bytes = db.scalar(select(func.coalesce(func.sum(Document.size_bytes), 0))) or 0
    pod_bytes = db.scalar(select(func.coalesce(func.sum(Podcast.audio_size), 0))) or 0
    chunk_bytes = db.scalar(select(func.coalesce(func.sum(PodcastChunk.size), 0))) or 0
    return int(doc_bytes + pod_bytes + chunk_bytes)


def build_dashboard(db: Session, period: Period, include_costs: bool, include_users: bool) -> dict:
    """Aggregate volumes and (when permitted) costs across the selected period."""
    now = utcnow()
    start, buckets = _bucket_defs(period, now)
    rates = admin_settings.get_effective_pricing(db)

    events = db.scalars(select(UsageEvent).where(UsageEvent.created_at >= start)).all()

    storage_bytes = current_storage_bytes(db)
    storage_gb = round(storage_bytes / BYTES_PER_GB, 4)
    storage_monthly_micros = int(round((storage_bytes / BYTES_PER_GB) * rates["s3_gb_month"] * pricing.MICROS))
    include_s3_cost = period in ("month", "year")

    series_map: Dict[str, dict] = {}
    for key, label in buckets:
        entry: dict = {
            "bucket": key,
            "label": label,
            "videos": 0,
            "pdfs": 0,
            "podcasts": 0,
            "other": 0,
        }
        if include_costs:
            entry["cost_by_provider"] = {p: 0 for p in PROVIDERS}
            entry["total_cost_micros"] = 0
        series_map[key] = entry

    by_provider: Dict[str, dict] = {
        p: {"provider": p, "calls": 0, "units_in": 0, "units_out": 0, "cost_micros": 0}
        for p in ("gemini_llm", "gemini_tts", "fish_tts", "transcript_api")
    }
    by_feature: Dict[str, dict] = {}
    by_user: Dict[str, dict] = {}

    totals = {
        "events": 0,
        "items_processed": 0,
        "videos": 0,
        "pdfs": 0,
        "podcasts": 0,
        "summaries": 0,
        "pages": 0,
        "video_minutes": 0.0,
        "podcast_minutes": 0.0,
        "cache_hits": 0,
        "storage_bytes": storage_bytes,
        "storage_gb": storage_gb,
    }
    total_cost_micros = 0
    month_key = f"{now.year:04d}-{now.month:02d}"
    month_spent_micros = 0

    for ev in events:
        bkey = _event_bucket(ev.created_at, period)
        row = series_map.get(bkey)
        totals["events"] += 1
        if ev.cached:
            totals["cache_hits"] += 1
        totals["items_processed"] += ev.volume_items
        totals["pages"] += ev.volume_pages

        if ev.feature == "video_analysis":
            totals["videos"] += ev.volume_items
            totals["video_minutes"] += ev.volume_seconds / 60.0
            if row:
                row["videos"] += ev.volume_items
        elif ev.feature == "pdf_analysis":
            totals["pdfs"] += ev.volume_items
            if row:
                row["pdfs"] += ev.volume_items
        elif ev.feature in ("podcast_script", "podcast_tts"):
            if ev.feature == "podcast_script":
                totals["podcasts"] += ev.volume_items
                if row:
                    row["podcasts"] += ev.volume_items
            totals["podcast_minutes"] += ev.volume_seconds / 60.0
        elif ev.feature == "project_summary":
            totals["summaries"] += ev.volume_items
            if row:
                row["other"] += ev.volume_items
        elif row and ev.volume_items:
            row["other"] += ev.volume_items

        if not ev.cached:
            p_entry = by_provider.setdefault(
                ev.provider, {"provider": ev.provider, "calls": 0, "units_in": 0, "units_out": 0, "cost_micros": 0}
            )
            p_entry["calls"] += 1
            p_entry["units_in"] += ev.units_in
            p_entry["units_out"] += ev.units_out
            p_entry["cost_micros"] += ev.cost_micros

        f_entry = by_feature.setdefault(
            ev.feature, {"feature": ev.feature, "calls": 0, "items": 0, "cache_hits": 0, "cost_micros": 0}
        )
        f_entry["calls"] += 1
        f_entry["items"] += ev.volume_items
        if ev.cached:
            f_entry["cache_hits"] += 1
        f_entry["cost_micros"] += ev.cost_micros

        if ev.user_id:
            u_entry = by_user.setdefault(ev.user_id, {"user_id": ev.user_id, "calls": 0, "cost_micros": 0})
            u_entry["calls"] += 1
            u_entry["cost_micros"] += ev.cost_micros

        total_cost_micros += ev.cost_micros
        if _event_bucket(ev.created_at, "month") == month_key:
            month_spent_micros += ev.cost_micros

        if include_costs and row is not None and not ev.cached:
            if ev.provider in row["cost_by_provider"]:
                row["cost_by_provider"][ev.provider] += ev.cost_micros
            row["total_cost_micros"] += ev.cost_micros

    # Add R2/S3 storage cost to the current bucket in monthly / yearly views
    s3_period_micros = 0
    if include_s3_cost and storage_monthly_micros > 0:
        current_bkey = month_key if period == "month" else f"{now.year:04d}"
        s3_period_micros = storage_monthly_micros
        total_cost_micros += s3_period_micros
        month_spent_micros += storage_monthly_micros
        if include_costs and current_bkey in series_map:
            series_map[current_bkey]["cost_by_provider"]["s3_storage"] += s3_period_micros
            series_map[current_bkey]["total_cost_micros"] += s3_period_micros

    totals["video_minutes"] = round(totals["video_minutes"], 1)
    totals["podcast_minutes"] = round(totals["podcast_minutes"], 1)
    if include_costs:
        totals["total_cost_usd"] = pricing.usd(total_cost_micros)
        totals["storage_monthly_cost_usd"] = pricing.usd(storage_monthly_micros)
        totals["monthly_budget_usd"] = get_podcast_monthly_budget_usd()
        totals["month_spent_usd"] = pricing.usd(month_spent_micros)

    # Convert series micros -> USD (or strip when include_costs is False)
    series_out = []
    for key, _label in buckets:
        entry = series_map[key]
        if include_costs:
            entry["cost_by_provider"] = {p: pricing.usd(v) for p, v in entry["cost_by_provider"].items()}
            entry["total_cost_usd"] = pricing.usd(entry.pop("total_cost_micros"))
        series_out.append(entry)

    provider_out = []
    for p in ("gemini_llm", "gemini_tts", "fish_tts", "transcript_api"):
        pe = by_provider[p]
        item = {"provider": pe["provider"], "calls": pe["calls"], "units_in": pe["units_in"], "units_out": pe["units_out"]}
        if include_costs:
            item["cost_usd"] = pricing.usd(pe["cost_micros"])
        provider_out.append(item)
    if include_s3_cost:
        s3_row: dict = {"provider": "s3_storage", "calls": 1 if storage_bytes else 0, "units_in": storage_bytes, "units_out": 0}
        if include_costs:
            s3_row["cost_usd"] = pricing.usd(s3_period_micros)
        provider_out.append(s3_row)

    feature_out = []
    for fe in sorted(by_feature.values(), key=lambda r: (-r["cost_micros"], -r["calls"])):
        item = {"feature": fe["feature"], "calls": fe["calls"], "items": fe["items"], "cache_hits": fe["cache_hits"]}
        if include_costs:
            item["cost_usd"] = pricing.usd(fe["cost_micros"])
        feature_out.append(item)

    top_users_out = None
    if include_users:
        user_ids = list(by_user.keys())
        users_map = {
            u.id: u for u in db.scalars(select(User).where(User.id.in_(user_ids))).all()
        } if user_ids else {}
        top_users_out = []
        for ue in sorted(by_user.values(), key=lambda r: (-r["cost_micros"], -r["calls"]))[:15]:
            u = users_map.get(ue["user_id"])
            row_u: dict = {
                "user_id": ue["user_id"],
                "email": u.email if u else ue["user_id"],
                "name": u.name if u else None,
                "calls": ue["calls"],
            }
            if include_costs:
                row_u["cost_usd"] = pricing.usd(ue["cost_micros"])
            top_users_out.append(row_u)

    return {
        "period": period,
        "can_see_costs": include_costs,
        "includes_s3_cost": include_s3_cost,
        "totals": totals,
        "series": series_out,
        "by_provider": provider_out,
        "by_feature": feature_out,
        "top_users": top_users_out,
    }
