"""Owner-configurable settings stored in AppMeta: admin cost visibility and provider unit prices."""
import json
from typing import Optional

from sqlalchemy.orm import Session

from .config import get_gemini_model, get_gemini_tts_model, get_fish_model
from .models import AppMeta
from . import pricing

ADMIN_COSTS_KEY = "owner_admin_can_see_costs"
PRICING_KEY = "owner_pricing_overrides"
RSS_POLICIES_KEY = "admin_rss_plan_policies"
CHAT_MODELS_KEY = "admin_chat_models_by_plan"

PLAN_TIERS = ("free", "admin", "owner")

DEFAULT_TRANSCRIPT_CREDIT_USD = 0.005
DEFAULT_S3_GB_MONTH_USD = 0.015

PRICING_FIELDS = (
    "gemini_llm_input_per_m",
    "gemini_llm_output_per_m",
    "gemini_tts_input_per_m",
    "gemini_tts_output_per_m",
    "fish_tts_per_m_bytes",
    "transcript_api_per_credit",
    "s3_gb_month",
)


def default_pricing() -> dict:
    """Default unit prices (USD) derived from pricing.py tables and current configured models."""
    llm_in, llm_out = pricing.script_price(get_gemini_model()) or (0.30, 2.50)
    tts_in, tts_out = pricing.gemini_tts_price(get_gemini_tts_model()) or (0.50, 9.00)
    fish = pricing.fish_price(get_fish_model())
    if fish is None:
        fish = 15.0
    return {
        "gemini_llm_input_per_m": float(llm_in),
        "gemini_llm_output_per_m": float(llm_out),
        "gemini_tts_input_per_m": float(tts_in),
        "gemini_tts_output_per_m": float(tts_out),
        "fish_tts_per_m_bytes": float(fish),
        "transcript_api_per_credit": DEFAULT_TRANSCRIPT_CREDIT_USD,
        "s3_gb_month": DEFAULT_S3_GB_MONTH_USD,
    }


def admin_can_see_costs(db: Session) -> bool:
    row = db.get(AppMeta, ADMIN_COSTS_KEY)
    return row is not None and row.value.strip().lower() == "true"


def set_admin_can_see_costs(db: Session, enabled: bool) -> bool:
    row = db.get(AppMeta, ADMIN_COSTS_KEY)
    val = "true" if enabled else "false"
    if row is None:
        db.add(AppMeta(key=ADMIN_COSTS_KEY, value=val))
    else:
        row.value = val
    db.commit()
    return enabled


def get_pricing_overrides(db: Session) -> dict:
    row = db.get(AppMeta, PRICING_KEY)
    if row is None:
        return {}
    try:
        parsed = json.loads(row.value)
    except ValueError:
        return {}
    if not isinstance(parsed, dict):
        return {}
    out = {}
    for key in PRICING_FIELDS:
        if key in parsed and isinstance(parsed[key], (int, float)) and parsed[key] >= 0:
            out[key] = float(parsed[key])
    return out


def get_effective_pricing(db: Session) -> dict:
    effective = default_pricing()
    effective.update(get_pricing_overrides(db))
    return effective


def set_pricing_overrides(db: Session, values: Optional[dict]) -> dict:
    """Save owner pricing overrides (pass None or empty dict to reset to defaults)."""
    row = db.get(AppMeta, PRICING_KEY)
    if not values:
        if row is not None:
            db.delete(row)
            db.commit()
        return default_pricing()
    current = get_pricing_overrides(db)
    for key in PRICING_FIELDS:
        if key in values:
            val = values[key]
            if val is None:
                current.pop(key, None)
            else:
                current[key] = max(0.0, float(val))
    payload = json.dumps(current)
    if row is None:
        db.add(AppMeta(key=PRICING_KEY, value=payload))
    else:
        row.value = payload
    db.commit()
    return get_effective_pricing(db)


def default_rss_policies() -> dict:
    """Default RSS & Auto-Podcast policies per plan.

    - Starts with on-demand summarization (eager_mode_allowed = False).
    - Retention in days per plan; None means infinite retention.
    - Auto-podcast schedules enabled for all users now (ready to restrict to paid plans later).
    """
    return {
        "eager_mode_allowed": False,
        "eager_plans": {"free": False, "admin": False, "owner": False},
        "retention_days": {"free": 60, "admin": 180, "owner": None},
        "auto_podcast_plans": {"free": True, "admin": True, "owner": True},
        "auto_analyze_capture_plans": {"free": True, "admin": True, "owner": True},
        "topic_podcast_search_plans": {"free": False, "admin": True, "owner": True},
    }


def _normalize_retention(val) -> Optional[int]:
    if val is None or val == "infinite" or val == 0:
        return None
    if isinstance(val, (int, float)) and int(val) > 0:
        return min(3650, int(val))
    return 60


def get_rss_policies(db: Session) -> dict:
    base = default_rss_policies()
    row = db.get(AppMeta, RSS_POLICIES_KEY)
    if row is None:
        return base
    try:
        parsed = json.loads(row.value)
    except ValueError:
        return base
    if not isinstance(parsed, dict):
        return base
    if isinstance(parsed.get("eager_mode_allowed"), bool):
        base["eager_mode_allowed"] = parsed["eager_mode_allowed"]
    if isinstance(parsed.get("eager_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in parsed["eager_plans"]:
                base["eager_plans"][tier] = bool(parsed["eager_plans"][tier])
    if isinstance(parsed.get("retention_days"), dict):
        for tier in PLAN_TIERS:
            if tier in parsed["retention_days"]:
                base["retention_days"][tier] = _normalize_retention(parsed["retention_days"][tier])
    if isinstance(parsed.get("auto_podcast_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in parsed["auto_podcast_plans"]:
                base["auto_podcast_plans"][tier] = bool(parsed["auto_podcast_plans"][tier])
    if isinstance(parsed.get("auto_analyze_capture_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in parsed["auto_analyze_capture_plans"]:
                base["auto_analyze_capture_plans"][tier] = bool(parsed["auto_analyze_capture_plans"][tier])
    if isinstance(parsed.get("topic_podcast_search_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in parsed["topic_podcast_search_plans"]:
                base["topic_podcast_search_plans"][tier] = bool(parsed["topic_podcast_search_plans"][tier])
    return base


def set_rss_policies(db: Session, updates: dict) -> dict:
    current = get_rss_policies(db)
    if "eager_mode_allowed" in updates and updates["eager_mode_allowed"] is not None:
        current["eager_mode_allowed"] = bool(updates["eager_mode_allowed"])
    if isinstance(updates.get("eager_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in updates["eager_plans"]:
                current["eager_plans"][tier] = bool(updates["eager_plans"][tier])
    if isinstance(updates.get("retention_days"), dict):
        for tier in PLAN_TIERS:
            if tier in updates["retention_days"]:
                current["retention_days"][tier] = _normalize_retention(updates["retention_days"][tier])
    if isinstance(updates.get("auto_podcast_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in updates["auto_podcast_plans"]:
                current["auto_podcast_plans"][tier] = bool(updates["auto_podcast_plans"][tier])
    if isinstance(updates.get("auto_analyze_capture_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in updates["auto_analyze_capture_plans"]:
                current["auto_analyze_capture_plans"][tier] = bool(updates["auto_analyze_capture_plans"][tier])
    if isinstance(updates.get("topic_podcast_search_plans"), dict):
        for tier in PLAN_TIERS:
            if tier in updates["topic_podcast_search_plans"]:
                current["topic_podcast_search_plans"][tier] = bool(updates["topic_podcast_search_plans"][tier])
    row = db.get(AppMeta, RSS_POLICIES_KEY)
    payload = json.dumps(current)
    if row is None:
        db.add(AppMeta(key=RSS_POLICIES_KEY, value=payload))
    else:
        row.value = payload
    db.commit()
    return current


def is_eager_enabled_for_plan(db: Session, plan: str) -> bool:
    pol = get_rss_policies(db)
    return bool(pol["eager_mode_allowed"] and pol["eager_plans"].get(plan, False))


def retention_days_for_plan(db: Session, plan: str) -> Optional[int]:
    pol = get_rss_policies(db)
    return pol["retention_days"].get(plan, 60)


def is_auto_podcast_enabled_for_plan(db: Session, plan: str) -> bool:
    pol = get_rss_policies(db)
    return bool(pol["auto_podcast_plans"].get(plan, True))


def is_auto_analyze_capture_enabled_for_plan(db: Session, plan: str) -> bool:
    pol = get_rss_policies(db)
    return bool(pol["auto_analyze_capture_plans"].get(plan, True))


def is_topic_podcast_search_enabled_for_plan(db: Session, plan: str) -> bool:
    """Google Search grounding for on-the-fly topic podcasts (disabled on free plan, enabled on paid/admin/owner)."""
    pol = get_rss_policies(db)
    default = plan != "free"
    return bool(pol["topic_podcast_search_plans"].get(plan, default))


def default_chat_models() -> dict:
    """Default Gemini model used for document chat, per plan tier."""
    default_model = get_gemini_model()
    return {tier: default_model for tier in PLAN_TIERS}


def get_chat_models(db: Session) -> dict:
    base = default_chat_models()
    row = db.get(AppMeta, CHAT_MODELS_KEY)
    if row is None:
        return base
    try:
        parsed = json.loads(row.value)
    except ValueError:
        return base
    if isinstance(parsed, dict):
        for tier in PLAN_TIERS:
            val = parsed.get(tier)
            if isinstance(val, str) and val.strip():
                base[tier] = val.strip()[:100]
    return base


def set_chat_models(db: Session, updates: dict) -> dict:
    current = get_chat_models(db)
    default_model = get_gemini_model()
    for tier in PLAN_TIERS:
        if tier in updates:
            val = updates[tier]
            if val is None or (isinstance(val, str) and not val.strip()):
                current[tier] = default_model
            elif isinstance(val, str):
                current[tier] = val.strip()[:100]
    row = db.get(AppMeta, CHAT_MODELS_KEY)
    payload = json.dumps(current)
    if row is None:
        db.add(AppMeta(key=CHAT_MODELS_KEY, value=payload))
    else:
        row.value = payload
    db.commit()
    return current


def chat_model_for_plan(db: Session, plan: str) -> str:
    models = get_chat_models(db)
    return models.get(plan) or get_gemini_model()
