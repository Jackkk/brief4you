"""Service layer for editable UI texts: seeding, in-memory cache, versioning, and bounded history."""
import json
import re
import threading
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from . import events
from .models import AppMeta, LanguageDemand, UiText, UiTextCheck, UiTextHistory, utcnow
from .schemas import iso8601

SEED_PATH = Path(__file__).resolve().parent / "data" / "ui_texts_seed.json"
VERSION_KEY = "ui_texts_version"
SUPPORTED_LANGUAGES: Tuple[str, ...] = ("en", "fr")
PLATFORMS: Tuple[str, ...] = ("shared", "web", "extension", "ios", "android")
MAX_HISTORY_PER_FIELD = 20

_PLACEHOLDER_RE = re.compile(r"\{[a-zA-Z0-9_]+\}|%@|%d|%[0-9]+\$@")

_cache_lock = threading.Lock()
_cache: Optional[dict] = None


def _extract_placeholders(text: str) -> List[str]:
    return sorted(set(_PLACEHOLDER_RE.findall(text or "")))


def _load_seed() -> List[dict]:
    if not SEED_PATH.exists():
        return []
    with SEED_PATH.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    return data if isinstance(data, list) else []


def _get_version_db(db: Session) -> int:
    row = db.get(AppMeta, VERSION_KEY)
    if row and row.value:
        try:
            return int(row.value)
        except ValueError:
            pass
    return 1


def _bump_version_db(db: Session) -> int:
    next_version = _get_version_db(db) + 1
    row = db.get(AppMeta, VERSION_KEY)
    if row is None:
        db.add(AppMeta(key=VERSION_KEY, value=str(next_version)))
    else:
        row.value = str(next_version)
    return next_version


def invalidate_cache() -> None:
    global _cache
    with _cache_lock:
        _cache = None


def seed_if_missing(db: Session) -> int:
    """Insert missing (key, platform, lang) rows from the seed catalog without overwriting admin edits."""
    entries = _load_seed()
    if not entries:
        return 0

    existing = {
        (k, p, lg)
        for k, p, lg in db.execute(select(UiText.key, UiText.platform, UiText.lang)).all()
    }
    now = utcnow()
    added = 0
    for entry in entries:
        key = entry.get("key")
        platform = entry.get("platform", "web")
        screen = entry.get("screen", "general")
        max_len = entry.get("max_length")
        if not key:
            continue
        for lang in SUPPORTED_LANGUAGES:
            if (key, platform, lang) in existing:
                continue
            val = entry.get(lang, "")
            if not isinstance(val, str):
                val = ""
            db.add(
                UiText(
                    key=key,
                    platform=platform,
                    screen=screen,
                    lang=lang,
                    value=val,
                    default_value=val,
                    max_length=max_len,
                    updated_at=now,
                    updated_by=None,
                )
            )
            added += 1

    # Ensure version key exists.
    if db.get(AppMeta, VERSION_KEY) is None:
        db.add(AppMeta(key=VERSION_KEY, value="1"))

    if added > 0:
        db.commit()
        invalidate_cache()
    else:
        db.commit()
    return added


def _build_cache(db: Session) -> dict:
    """Build in-memory override map: { version, overrides: { lang: { platform: { key: value } } } }."""
    version = _get_version_db(db)
    rows = db.scalars(select(UiText).where(UiText.value != UiText.default_value)).all()
    overrides: Dict[str, Dict[str, Dict[str, str]]] = {}
    for row in rows:
        overrides.setdefault(row.lang, {}).setdefault(row.platform, {})[row.key] = row.value
    return {"version": version, "overrides": overrides}


def get_cached_bundle(db: Session) -> dict:
    global _cache
    with _cache_lock:
        if _cache is not None:
            return _cache
    built = _build_cache(db)
    with _cache_lock:
        _cache = built
        return built


def get_public_overrides(
    db: Session,
    platform: Optional[str] = None,
    lang: Optional[str] = None,
) -> dict:
    """Return only customized overrides (compact payload) plus current version."""
    bundle = get_cached_bundle(db)
    version = bundle["version"]
    raw = bundle["overrides"]

    if platform:
        allowed_platforms = {platform, "shared"} if platform != "shared" else {"shared"}
        if platform == "extension":
            # Extension shares web i18n keys as well.
            allowed_platforms.add("web")
    else:
        allowed_platforms = None

    target_langs = [lang] if lang else list(raw.keys())
    flat: Dict[str, Dict[str, str]] = {}
    for lg in target_langs:
        by_plat = raw.get(lg)
        if not by_plat:
            continue
        merged: Dict[str, str] = {}
        # Apply shared first, then web (for extension), then specific platform so platform wins on tie.
        ordered = sorted(
            by_plat.keys(),
            key=lambda p: (0 if p == "shared" else 1 if p == "web" else 2),
        )
        for p in ordered:
            if allowed_platforms is not None and p not in allowed_platforms:
                continue
            merged.update(by_plat[p])
        if merged:
            flat[lg] = merged

    return {
        "version": version,
        "languages": list(SUPPORTED_LANGUAGES),
        "overrides": flat.get(lang, {}) if lang else flat,
    }


def list_admin_texts(db: Session) -> dict:
    """Full catalog grouped by (platform, key) for the Admin Texts editor."""
    rows = db.scalars(
        select(UiText).order_by(UiText.platform.asc(), UiText.screen.asc(), UiText.key.asc(), UiText.lang.asc())
    ).all()

    hist_rows = db.execute(
        select(
            UiTextHistory.text_key,
            UiTextHistory.platform,
            UiTextHistory.lang,
            func.count(UiTextHistory.id),
        ).group_by(UiTextHistory.text_key, UiTextHistory.platform, UiTextHistory.lang)
    ).all()
    hist_counts = {(k, p, lg): int(c) for k, p, lg, c in hist_rows}

    grouped: Dict[Tuple[str, str], dict] = {}
    for row in rows:
        gk = (row.platform, row.key)
        item = grouped.get(gk)
        if item is None:
            item = {
                "key": row.key,
                "platform": row.platform,
                "screen": row.screen,
                "max_length": row.max_length,
                "values": {},
                "defaults": {},
                "modified": {},
                "history_counts": {},
                "placeholders": [],
                "updated_at": None,
                "updated_by": None,
            }
            grouped[gk] = item
        item["values"][row.lang] = row.value
        item["defaults"][row.lang] = row.default_value
        item["modified"][row.lang] = row.value != row.default_value
        item["history_counts"][row.lang] = hist_counts.get((row.key, row.platform, row.lang), 0)
        ts = iso8601(row.updated_at)
        if ts and (item["updated_at"] is None or ts > item["updated_at"]):
            item["updated_at"] = ts
            item["updated_by"] = row.updated_by

    for item in grouped.values():
        ref_text = item["defaults"].get("en") or next(iter(item["defaults"].values()), "")
        item["placeholders"] = _extract_placeholders(ref_text)

    # Ensure deterministic platform order.
    plat_rank = {p: i for i, p in enumerate(PLATFORMS)}
    items = sorted(
        grouped.values(),
        key=lambda x: (plat_rank.get(x["platform"], 99), x["screen"], x["key"]),
    )
    # Dynamic language list: always start with base languages ("en", "fr"), then any added languages.
    seen_langs = set()
    lang_list: List[str] = []
    for base in SUPPORTED_LANGUAGES:
        lang_list.append(base)
        seen_langs.add(base)
    for row in rows:
        if row.lang not in seen_langs:
            lang_list.append(row.lang)
            seen_langs.add(row.lang)
    return {
        "version": _get_version_db(db),
        "languages": lang_list,
        "platforms": list(PLATFORMS),
        "items": items,
    }


def _record_history(db: Session, text_key: str, platform: str, lang: str, previous_value: str, changed_by: Optional[str]) -> None:
    db.add(
        UiTextHistory(
            text_key=text_key,
            platform=platform,
            lang=lang,
            value=previous_value,
            changed_at=utcnow(),
            changed_by=changed_by,
        )
    )
    db.flush()
    # Efficient bounded retention: keep only the latest MAX_HISTORY_PER_FIELD revisions per field.
    keep_ids = db.scalars(
        select(UiTextHistory.id)
        .where(
            UiTextHistory.text_key == text_key,
            UiTextHistory.platform == platform,
            UiTextHistory.lang == lang,
        )
        .order_by(UiTextHistory.id.desc())
        .limit(MAX_HISTORY_PER_FIELD)
    ).all()
    if len(keep_ids) == MAX_HISTORY_PER_FIELD:
        min_keep = min(keep_ids)
        db.execute(
            delete(UiTextHistory).where(
                UiTextHistory.text_key == text_key,
                UiTextHistory.platform == platform,
                UiTextHistory.lang == lang,
                UiTextHistory.id < min_keep,
            )
        )


def _sync_extension_settings_if_needed(db: Session, updated_keys: set) -> None:
    """Keep legacy /api/extension-settings in sync when those 3 keys are edited via Texts."""
    from . import extension_settings

    ext_keys = set(extension_settings.LIMITS.keys())
    touched = updated_keys & ext_keys
    if not touched:
        return
    rows = db.scalars(
        select(UiText).where(UiText.platform == "extension", UiText.key.in_(list(touched)))
    ).all()
    changes: Dict[str, Dict[str, str]] = {}
    for row in rows:
        changes.setdefault(row.key, {})[row.lang] = row.value if row.value != row.default_value else ""
    if changes:
        extension_settings.set_settings(db, changes)


def apply_batch_updates(db: Session, changes: List[dict], actor: Optional[str]) -> dict:
    """Apply multiple text edits in a single transaction, recording previous values in history."""
    if not changes:
        return {"updated": 0, "version": _get_version_db(db), "warnings": []}

    now = utcnow()
    updated_count = 0
    warnings: List[dict] = []
    touched_keys: set = set()

    for ch in changes:
        key = ch.get("key")
        platform = ch.get("platform")
        lang = ch.get("lang")
        raw_val = ch.get("value")
        if not key or not platform or not lang or not isinstance(raw_val, str):
            continue
        if lang not in SUPPORTED_LANGUAGES:
            continue

        row = db.scalar(
            select(UiText).where(UiText.key == key, UiText.platform == platform, UiText.lang == lang)
        )
        if row is None:
            continue

        new_val = raw_val
        if row.max_length and len(new_val) > row.max_length:
            new_val = new_val[: row.max_length]

        # Non-blocking placeholder warning (e.g. if {date} or {count} was removed).
        expected_ph = _extract_placeholders(row.default_value)
        if expected_ph:
            actual_ph = _extract_placeholders(new_val)
            missing = [p for p in expected_ph if p not in actual_ph]
            if missing:
                warnings.append({"key": key, "platform": platform, "lang": lang, "missing": missing})

        if new_val == row.value:
            continue

        _record_history(db, key, platform, lang, row.value, actor)
        row.value = new_val
        row.updated_at = now
        row.updated_by = actor
        updated_count += 1
        touched_keys.add(key)

        # If this row was flagged in Review, editing it automatically marks it as "resolved" (Reviewed).
        check = db.scalar(
            select(UiTextCheck).where(
                UiTextCheck.text_key == key,
                UiTextCheck.platform == platform,
                UiTextCheck.lang == lang,
            )
        )
        if check is not None and check.status == "flagged":
            check.status = "resolved"
            check.updated_at = now

    if updated_count > 0:
        version = _bump_version_db(db)
        db.commit()
        _sync_extension_settings_if_needed(db, touched_keys)
        invalidate_cache()
        events.notify_all("texts")
    else:
        version = _get_version_db(db)

    return {"updated": updated_count, "version": version, "warnings": warnings}


def reset_text(db: Session, key: str, platform: str, lang: str, actor: Optional[str]) -> dict:
    """Restore a single field back to its default_value, saving the previous value in history."""
    row = db.scalar(
        select(UiText).where(UiText.key == key, UiText.platform == platform, UiText.lang == lang)
    )
    if row is None:
        return {"updated": 0, "version": _get_version_db(db)}
    if row.value == row.default_value:
        return {"updated": 0, "version": _get_version_db(db), "value": row.value}

    _record_history(db, key, platform, lang, row.value, actor)
    row.value = row.default_value
    row.updated_at = utcnow()
    row.updated_by = actor
    version = _bump_version_db(db)
    db.commit()
    _sync_extension_settings_if_needed(db, {key})
    invalidate_cache()
    events.notify_all("texts")
    return {"updated": 1, "version": version, "value": row.value}


def get_history(db: Session, key: str, platform: str, lang: str) -> List[dict]:
    """Return previous values for a single field, newest first."""
    rows = db.scalars(
        select(UiTextHistory)
        .where(
            UiTextHistory.text_key == key,
            UiTextHistory.platform == platform,
            UiTextHistory.lang == lang,
        )
        .order_by(UiTextHistory.id.desc())
        .limit(MAX_HISTORY_PER_FIELD)
    ).all()
    return [
        {
            "id": r.id,
            "value": r.value,
            "changed_at": iso8601(r.changed_at),
            "changed_by": r.changed_by,
        }
        for r in rows
    ]


# ---------- Language demand & translation coverage ----------

def normalize_lang_code(raw: str) -> str:
    """'fr-FR,fr;q=0.9' -> 'fr-fr', sanitized to [a-z0-9-] max 16 chars."""
    first = (raw or "").split(",")[0].split(";")[0].strip().lower()
    cleaned = re.sub(r"[^a-z0-9-]", "", first)[:16]
    return cleaned or "en"


def record_language_demand(db: Session, platform: str, lang_code: str) -> None:
    """Increment the anonymous daily demand counter for `(platform, lang_code)`."""
    plat = (platform or "web").strip().lower()
    if plat not in ("web", "ios", "android", "extension"):
        plat = "web"
    code = normalize_lang_code(lang_code)
    day = utcnow().strftime("%Y-%m-%d")
    row = db.scalar(
        select(LanguageDemand).where(
            LanguageDemand.day == day,
            LanguageDemand.platform == plat,
            LanguageDemand.lang_code == code,
        )
    )
    if row is None:
        db.add(LanguageDemand(day=day, platform=plat, lang_code=code, count=1))
    else:
        row.count += 1
    db.commit()


def get_language_demand_summary(db: Session) -> dict:
    """Return aggregated language demand by platform and live UI translation coverage per language."""
    # Total distinct (key, platform) pairs from English (baseline).
    en_total = db.scalar(
        select(func.count()).select_from(UiText).where(UiText.lang == "en")
    ) or 0
    coverage_rows = db.execute(
        select(UiText.lang, func.count()).group_by(UiText.lang)
    ).all()
    coverage_by_lang = {lg: int(cnt) for lg, cnt in coverage_rows}

    demand_rows = db.execute(
        select(LanguageDemand.lang_code, LanguageDemand.platform, func.sum(LanguageDemand.count))
        .group_by(LanguageDemand.lang_code, LanguageDemand.platform)
    ).all()

    by_lang: Dict[str, dict] = {}
    for raw_code, plat, total in demand_rows:
        base = raw_code.split("-")[0]
        entry = by_lang.setdefault(raw_code, {
            "lang_code": raw_code,
            "base_lang": base,
            "total": 0,
            "by_platform": {"web": 0, "ios": 0, "android": 0, "extension": 0},
        })
        cnt = int(total or 0)
        entry["total"] += cnt
        if plat in entry["by_platform"]:
            entry["by_platform"][plat] += cnt

    items = []
    for code, entry in by_lang.items():
        base = entry["base_lang"]
        translated_count = coverage_by_lang.get(code) or coverage_by_lang.get(base) or 0
        pct = round((translated_count / en_total) * 100) if en_total > 0 else 0
        supported = base in SUPPORTED_LANGUAGES or translated_count > 0
        status = "complete" if (en_total > 0 and translated_count >= en_total) else ("partial" if translated_count > 0 else "missing")
        items.append({
            **entry,
            "supported": supported,
            "status": status,
            "translated_keys": translated_count,
            "total_keys": int(en_total),
            "coverage_pct": min(100, pct),
        })

    # Also surface supported languages even if they have 0 recorded hits yet.
    seen_bases = {i["base_lang"] for i in items}
    for lang in SUPPORTED_LANGUAGES:
        if lang not in seen_bases:
            translated_count = coverage_by_lang.get(lang, 0)
            pct = round((translated_count / en_total) * 100) if en_total > 0 else 0
            status = "complete" if (en_total > 0 and translated_count >= en_total) else ("partial" if translated_count > 0 else "missing")
            items.append({
                "lang_code": lang,
                "base_lang": lang,
                "total": 0,
                "by_platform": {"web": 0, "ios": 0, "android": 0, "extension": 0},
                "supported": True,
                "status": status,
                "translated_keys": translated_count,
                "total_keys": int(en_total),
                "coverage_pct": min(100, pct),
            })

    # Sort: missing translations with highest demand first, then by total demand desc.
    items.sort(key=lambda x: (0 if x["status"] == "missing" else 1, -x["total"], x["lang_code"]))
    return {
        "supported_languages": list(SUPPORTED_LANGUAGES),
        "total_ui_keys": int(en_total),
        "items": items,
    }
