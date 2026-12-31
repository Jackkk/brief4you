"""Runtime configuration overrides stored in AppMeta (`admin_runtime_config`).

Current environment variables from `config.py` remain the fallback defaults whenever
a field is not overridden here, so secrets and infra stay in Render while tunable
models, voices, quotas, budgets, and PDF limits can be edited live in Admin -> Configuration.
"""
import json
from typing import Any, Dict, Optional

from sqlalchemy.orm import Session

from . import config
from .models import AppMeta

RUNTIME_CONFIG_KEY = "admin_runtime_config"

STR_FIELDS = (
    "gemini_model",
    "podcast_script_model",
    "gemini_tts_model",
    "gemini_tts_voice_narrator",
    "gemini_tts_voice_host_a",
    "gemini_tts_voice_host_b",
    "fish_model",
    "fish_voice_narrator",
    "fish_voice_host_a",
    "fish_voice_host_b",
)

INT_FIELDS: Dict[str, int] = {
    "daily_analysis_limit": 0,
    "daily_chapter_limit": 0,
    "podcast_daily_limit": 0,
    "podcast_max_concurrent": 1,
    "podcast_max_queued": 1,
    "podcast_audio_url_minutes": 1,
    "pdf_max_mb": 1,
    "pdf_max_pages": 1,
    "pdf_scan_max_pages": 0,
    "pdf_scan_max_mb": 0,
}

FLOAT_FIELDS: Dict[str, float] = {
    "podcast_monthly_budget_usd": 0.0,
}

ALL_FIELDS = set(STR_FIELDS) | set(INT_FIELDS) | set(FLOAT_FIELDS)


def get_defaults() -> Dict[str, Any]:
    gem_voices = config.get_gemini_tts_voices()
    fish_voices = config.get_fish_voices()
    return {
        "gemini_model": config.get_gemini_model(),
        "podcast_script_model": config.get_podcast_script_model(),
        "gemini_tts_model": config.get_gemini_tts_model(),
        "gemini_tts_voice_narrator": gem_voices["narrator"],
        "gemini_tts_voice_host_a": gem_voices["A"],
        "gemini_tts_voice_host_b": gem_voices["B"],
        "fish_model": config.get_fish_model(),
        "fish_voice_narrator": fish_voices["narrator"],
        "fish_voice_host_a": fish_voices["A"],
        "fish_voice_host_b": fish_voices["B"],
        "daily_analysis_limit": config.get_daily_analysis_limit(),
        "daily_chapter_limit": config.get_daily_chapter_limit(),
        "podcast_daily_limit": config.get_podcast_daily_limit(),
        "podcast_monthly_budget_usd": config.get_podcast_monthly_budget_usd(),
        "podcast_max_concurrent": config.get_podcast_max_concurrent(),
        "podcast_max_queued": config.get_podcast_max_queued(),
        "podcast_audio_url_minutes": config.get_podcast_url_minutes(),
        "pdf_max_mb": config.get_pdf_max_bytes() // (1024 * 1024),
        "pdf_max_pages": config.get_pdf_max_pages(),
        "pdf_scan_max_pages": config.get_pdf_scan_max_pages(),
        "pdf_scan_max_mb": config.get_pdf_scan_max_bytes() // (1024 * 1024),
    }


def _coerce_value(key: str, value: Any) -> Any:
    if value is None:
        return None
    if key in STR_FIELDS:
        cleaned = str(value).strip()[:160]
        return cleaned or None
    if key in INT_FIELDS:
        minimum = INT_FIELDS[key]
        try:
            return max(minimum, int(value))
        except (TypeError, ValueError):
            return None
    if key in FLOAT_FIELDS:
        minimum = FLOAT_FIELDS[key]
        try:
            return max(minimum, float(value))
        except (TypeError, ValueError):
            return None
    return None


def get_overrides(db: Session) -> Dict[str, Any]:
    row = db.get(AppMeta, RUNTIME_CONFIG_KEY)
    if row is None:
        return {}
    try:
        parsed = json.loads(row.value)
    except ValueError:
        return {}
    if not isinstance(parsed, dict):
        return {}
    out: Dict[str, Any] = {}
    for key, raw in parsed.items():
        if key in ALL_FIELDS:
            coerced = _coerce_value(key, raw)
            if coerced is not None:
                out[key] = coerced
    return out


def get_effective(db: Session) -> Dict[str, Any]:
    effective = get_defaults()
    effective.update(get_overrides(db))
    return effective


def get_payload(db: Session) -> Dict[str, Any]:
    defaults = get_defaults()
    overrides = get_overrides(db)
    effective = dict(defaults)
    effective.update(overrides)
    return {
        "effective": effective,
        "overrides": overrides,
        "defaults": defaults,
    }


def update_overrides(db: Session, updates: Optional[Dict[str, Any]], reset: bool = False) -> Dict[str, Any]:
    row = db.get(AppMeta, RUNTIME_CONFIG_KEY)
    if reset:
        if row is not None:
            db.delete(row)
            db.commit()
        return get_payload(db)

    current = get_overrides(db)
    for key, raw in (updates or {}).items():
        if key not in ALL_FIELDS:
            continue
        coerced = _coerce_value(key, raw)
        if coerced is None:
            current.pop(key, None)
        else:
            current[key] = coerced

    payload = json.dumps(current)
    if row is None:
        db.add(AppMeta(key=RUNTIME_CONFIG_KEY, value=payload))
    else:
        row.value = payload
    db.commit()
    return get_payload(db)
