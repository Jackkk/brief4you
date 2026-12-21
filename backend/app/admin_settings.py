"""Owner-configurable settings stored in AppMeta: admin cost visibility and provider unit prices."""
import json
from typing import Optional

from sqlalchemy.orm import Session

from .config import get_gemini_model, get_gemini_tts_model, get_fish_model
from .models import AppMeta
from . import pricing

ADMIN_COSTS_KEY = "owner_admin_can_see_costs"
PRICING_KEY = "owner_pricing_overrides"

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
