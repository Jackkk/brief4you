"""AI-assisted UI translation & naturalness review for Admin -> Texts.

- Adding a new language translates all English `ui_texts` rows in batches (~70 items/call)
  while strictly preserving placeholders (`{name}`, `%@`, `%d`, etc.).
- Checking ("Review") uses SHA-256 delta hashing over `(en_value, target_value)` so unchanged
  rows (including accepted `ok` and admin-approved `keep` rows) are never re-sent to the LLM.
"""
import hashlib
import json
import re
import threading
from typing import Dict, List, Optional, Tuple

from google import genai
from google.genai import types
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import events, text_service
from .config import get_gemini_api_key, get_gemini_model
from .models import AppMeta, UiText, UiTextCheck, utcnow

TRANSLATE_BATCH_SIZE = 70
REVIEW_BATCH_SIZE = 80
AI_TIMEOUT_SECONDS = 120
_PLACEHOLDER_RE = re.compile(r"\{[a-zA-Z0-9_]+\}|%@|%d|%[0-9]+\$@")
_BRAND_OR_SYMBOL_RE = re.compile(r"^[\s\d\W_]+$|^(Brief4you|YouTube|PDF|RSS|Google|Fish Audio|Chrome|iOS|Android)$", re.I)

# International words whose presence alone must NEVER trigger a naturalness review.
INTERNATIONAL_WORDS = (
    "prompt", "prompts", "podcast", "podcasts", "weekend", "week-end", "email", "e-mail",
    "mail", "mails", "streaming", "chat", "brief", "briefs", "feedback", "dashboard",
    "marketing", "login", "logout", "online", "offline", "ok", "beta", "admin", "api",
    "url", "urls", "pdf", "pdfs", "rss", "ai", "ia", "app", "apps", "web", "browser",
    "chrome", "safari", "ios", "android", "iphone", "youtube", "google", "fish audio",
    "brief4you", "widget", "widgets", "token", "tokens", "markdown", "json", "xml",
    "podcasting", "design", "focus", "bug", "bugs", "cache", "sync", "tag", "tags",
)

REVIEW_INTL_WORDS_KEY = "text_review_intl_words"
REVIEW_PROMPT_KEY = "text_review_prompt"

DEFAULT_REVIEW_PROMPT = (
    "Flag ONLY strings where `target` contains words or expressions that are NOT regular, natural, "
    "or accepted usage in everyday {target_label} — for example:\n"
    "- Accidentally untranslated English words or awkward calques (e.g. 'keypoint' in French).\n"
    "- Wrong language or clear spelling/grammar mistakes.\n"
    "DO NOT flag:\n"
    "- International / widely accepted words: {intl_list}.\n"
    "  The presence of any of these words is NOT sufficient to trigger a review.\n"
    "- Format placeholders and printf tokens (%@, %d, %1$@, %s, {name}, {count}, etc.). "
    "  Never mention or flag these tokens."
)


def get_check_settings(db: Session) -> dict:
    words_row = db.get(AppMeta, REVIEW_INTL_WORDS_KEY)
    prompt_row = db.get(AppMeta, REVIEW_PROMPT_KEY)
    if words_row and words_row.value.strip():
        try:
            parsed = json.loads(words_row.value)
            words = [str(w).strip().lower() for w in parsed if str(w).strip()] if isinstance(parsed, list) else list(INTERNATIONAL_WORDS)
        except ValueError:
            words = list(INTERNATIONAL_WORDS)
    else:
        words = list(INTERNATIONAL_WORDS)
    prompt = prompt_row.value.strip() if prompt_row and prompt_row.value.strip() else DEFAULT_REVIEW_PROMPT
    return {
        "international_words": words,
        "default_international_words": list(INTERNATIONAL_WORDS),
        "prompt": prompt,
        "default_prompt": DEFAULT_REVIEW_PROMPT,
        "is_default_words": words == list(INTERNATIONAL_WORDS),
        "is_default_prompt": prompt == DEFAULT_REVIEW_PROMPT,
    }


def set_check_settings(db: Session, international_words: Optional[List[str]] = None,
                       prompt: Optional[str] = None) -> dict:
    if international_words is not None:
        cleaned: List[str] = []
        seen = set()
        for w in international_words:
            tok = str(w or "").strip().lower()
            if tok and tok not in seen:
                seen.add(tok)
                cleaned.append(tok)
        row = db.get(AppMeta, REVIEW_INTL_WORDS_KEY)
        payload = json.dumps(cleaned, ensure_ascii=False)
        if row is None:
            db.add(AppMeta(key=REVIEW_INTL_WORDS_KEY, value=payload))
        else:
            row.value = payload
    if prompt is not None:
        cleaned_prompt = prompt.strip()
        row = db.get(AppMeta, REVIEW_PROMPT_KEY)
        if row is None:
            db.add(AppMeta(key=REVIEW_PROMPT_KEY, value=cleaned_prompt))
        else:
            row.value = cleaned_prompt
    db.commit()
    return get_check_settings(db)


def reset_check_settings(db: Session) -> dict:
    for key in (REVIEW_INTL_WORDS_KEY, REVIEW_PROMPT_KEY):
        row = db.get(AppMeta, key)
        if row is not None:
            db.delete(row)
    db.commit()
    return get_check_settings(db)

# Live in-memory progress while a language review runs: {lang: {checked, total, percent}}.
_review_progress_lock = threading.Lock()
_review_progress: Dict[str, dict] = {}


def _set_progress(lang: str, checked: int, total: int) -> None:
    pct = 100 if total <= 0 else min(99, int(round((checked / total) * 100)))
    with _review_progress_lock:
        _review_progress[lang] = {"checked": checked, "total": total, "percent": pct}


def _clear_progress(lang: str) -> None:
    with _review_progress_lock:
        _review_progress.pop(lang, None)


def get_review_progress(lang: str) -> Optional[dict]:
    code = _clean_lang_code(lang)
    with _review_progress_lock:
        return dict(_review_progress[code]) if code in _review_progress else None


def _is_only_international_or_token(en_text: str, target_text: str, note: str,
                                    intl_words: Tuple[str, ...] = INTERNATIONAL_WORDS) -> bool:
    """Deterministic guard: drop flags whose only reason is a format token (%@, %d, {x}) or international word."""
    note_l = (note or "").lower()
    if any(tok in note_l for tok in ("%@", "%d", "%s", "$@", "placeholder", "token")):
        return True
    stripped_target = _PLACEHOLDER_RE.sub(" ", target_text or "").strip().lower()
    if not stripped_target:
        return True
    intl_set = {w.lower() for w in intl_words}
    quoted = re.findall(r"['\"«»“”]([a-zA-Z0-9-]+)['\"«»“”]", note_l)
    if quoted and all(q in intl_set for q in quoted):
        return True
    return False


def content_hash(en_text: str, target_text: str) -> str:
    raw = f"{en_text or ''}::{target_text or ''}".encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


def _strip_fences(raw: str) -> str:
    text = (raw or "").strip()
    if text.startswith("```"):
        text = re.sub(r"^```(?:json)?\s*", "", text, flags=re.IGNORECASE)
        text = re.sub(r"\s*```$", "", text)
    return text.strip()


def _gemini_json_call(system_instruction: str, user_prompt: str) -> dict:
    api_key = get_gemini_api_key()
    if not api_key:
        raise RuntimeError("GEMINI_API_KEY is not configured")
    client = genai.Client(
        api_key=api_key,
        http_options=types.HttpOptions(timeout=AI_TIMEOUT_SECONDS * 1000,
                                       retry_options=types.HttpRetryOptions(attempts=1)),
    )
    response = client.models.generate_content(
        model=get_gemini_model(),
        contents=user_prompt,
        config=types.GenerateContentConfig(
            system_instruction=system_instruction,
            response_mime_type="application/json",
            temperature=0.2,
        ),
    )
    parsed = json.loads(_strip_fences(response.text or "{}"))
    return parsed if isinstance(parsed, dict) else {}


def call_translate_batch(target_lang: str, target_label: str, items: List[dict]) -> Dict[str, str]:
    """Translate a batch of `{id, en}` items into `target_label`. Kept separate so tests can mock it."""
    system = (
        f"You are a professional software UI localizer. Translate every English UI string into natural, "
        f"idiomatic {target_label} ({target_lang}).\n"
        "Rules:\n"
        "- Preserve ALL format placeholders verbatim (e.g. {name}, {count}, %@, %d, %1$@).\n"
        "- Preserve brand names (Brief4you, YouTube, PDF, RSS, Google, Fish Audio, Chrome, iOS, Android).\n"
        "- Keep UI labels concise and natural for buttons/menus.\n"
        '- Return ONLY valid JSON: {"translations": {"<id>": "<translated text>"}}.'
    )
    payload = [{"id": item["id"], "en": item["en"]} for item in items]
    data = _gemini_json_call(system, json.dumps(payload, ensure_ascii=False))
    raw_map = data.get("translations") if isinstance(data.get("translations"), dict) else data
    out: Dict[str, str] = {}
    for item in items:
        val = raw_map.get(item["id"])
        if isinstance(val, str) and val.strip():
            out[item["id"]] = val.strip()
    return out


def call_review_batch(target_lang: str, target_label: str, items: List[dict],
                      intl_words: Optional[List[str]] = None,
                      prompt_template: Optional[str] = None) -> Dict[str, dict]:
    """Review a batch of `{id, en, target}` items for naturalness in `target_label`.
    Returns `{id: {"note": str, "suggestion": str}}` ONLY for flagged items.
    Kept separate so tests can mock it.
    """
    active_words = tuple(intl_words) if intl_words is not None else INTERNATIONAL_WORDS
    intl_list = ", ".join(active_words)
    template = (prompt_template or DEFAULT_REVIEW_PROMPT).strip()
    body = (
        template
        .replace("{target_label}", target_label)
        .replace("{target_lang}", target_lang)
        .replace("{intl_list}", intl_list)
    )
    system = (
        f"You are a native {target_label} ({target_lang}) UI copy reviewer.\n"
        f"{body}\n"
        "For each flagged item, provide:\n"
        "- `note`: concise reason (max 120 chars), e.g. \"'keypoint' is not standard French; use 'point clé'.\"\n"
        f"- `suggestion`: natural {target_label} UI translation of `en` preserving all placeholders.\n"
        'Return ONLY valid JSON: {"flagged": [{"id": "<id>", "note": "...", "suggestion": "..."}]}.'
    )
    payload = [{"id": item["id"], "en": item["en"], "target": item["target"]} for item in items]
    data = _gemini_json_call(system, json.dumps(payload, ensure_ascii=False))
    flagged_list = data.get("flagged") if isinstance(data.get("flagged"), list) else []
    by_id = {item["id"]: item for item in items}
    out: Dict[str, dict] = {}
    for entry in flagged_list:
        if not isinstance(entry, dict):
            continue
        item_id = entry.get("id")
        if not isinstance(item_id, str):
            continue
        note = str(entry.get("note") or "").strip()[:300]
        suggestion = str(entry.get("suggestion") or "").strip()
        src = by_id.get(item_id)
        if src and _is_only_international_or_token(src["en"], src["target"], note, active_words):
            continue
        out[item_id] = {"note": note, "suggestion": suggestion}
    return out


def _clean_lang_code(raw: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9-]", "", (raw or "").strip())[:10]
    if not cleaned:
        raise ValueError("Invalid language code")
    # Preserve canonical casing like en-GB, nl-BE, pt-BR, es-ES, fr-CA
    if "-" in cleaned:
        parts = cleaned.split("-", 1)
        return f"{parts[0].lower()}-{parts[1].upper()}"
    return cleaned.lower()


def add_language_with_ai(db: Session, lang_code: str, lang_label: str, actor: Optional[str]) -> dict:
    """Create missing `ui_texts` rows for `lang_code` by AI-translating all English rows in batches."""
    code = _clean_lang_code(lang_code)
    if code == "en":
        raise ValueError("English is already the base language.")

    en_rows = db.scalars(select(UiText).where(UiText.lang == "en")).all()
    existing_keys = {
        (k, p)
        for k, p in db.execute(select(UiText.key, UiText.platform).where(UiText.lang == code)).all()
    }
    missing = [r for r in en_rows if (r.key, r.platform) not in existing_keys]
    if not missing:
        return {"lang": code, "added": 0, "total": len(en_rows), "version": text_service._get_version_db(db)}

    to_translate = [
        {"id": f"{r.platform}::{r.key}", "row": r, "en": r.value or r.default_value}
        for r in missing
        if (r.value or r.default_value).strip()
    ]
    translated_map: Dict[str, str] = {}
    for start in range(0, len(to_translate), TRANSLATE_BATCH_SIZE):
        batch = to_translate[start : start + TRANSLATE_BATCH_SIZE]
        translated_map.update(call_translate_batch(code, lang_label or code, batch))

    now = utcnow()
    added = 0
    for r in missing:
        item_id = f"{r.platform}::{r.key}"
        en_val = r.value or r.default_value
        val = translated_map.get(item_id, en_val)
        if r.max_length and len(val) > r.max_length:
            val = val[: r.max_length]
        db.add(
            UiText(
                key=r.key,
                platform=r.platform,
                screen=r.screen,
                lang=code,
                value=val,
                default_value=val,
                max_length=r.max_length,
                updated_at=now,
                updated_by=actor,
            )
        )
        added += 1

    version = text_service._bump_version_db(db)
    db.commit()
    text_service.invalidate_cache()
    events.notify_all("texts")
    return {"lang": code, "added": added, "total": len(en_rows), "version": version}


def _review_items_for_lang(db: Session, lang: str) -> dict:
    """Zero-LLM DB read returning flagged/keep/resolved review items and X/Y counts for `lang`."""
    checks = db.scalars(
        select(UiTextCheck).where(
            UiTextCheck.lang == lang,
            UiTextCheck.status.in_(("flagged", "keep", "resolved")),
        )
    ).all()
    if not checks:
        return {"lang": lang, "total": 0, "resolved": 0, "items": []}

    keys = {c.text_key for c in checks}
    rows = db.scalars(
        select(UiText).where(UiText.key.in_(keys), UiText.lang.in_(("en", lang)))
    ).all()
    by_tuple: Dict[Tuple[str, str, str], UiText] = {(r.platform, r.key, r.lang): r for r in rows}

    items = []
    resolved = 0
    for c in checks:
        en_row = by_tuple.get((c.platform, c.text_key, "en"))
        target_row = by_tuple.get((c.platform, c.text_key, lang))
        if c.status in ("keep", "resolved"):
            resolved += 1
        items.append({
            "key": c.text_key,
            "platform": c.platform,
            "screen": target_row.screen if target_row else (en_row.screen if en_row else "general"),
            "en": en_row.value if en_row else "",
            "target": target_row.value if target_row else "",
            "status": c.status,
            "note": c.note or "",
            "suggestion": c.suggestion or "",
            "updated_at": c.updated_at.isoformat() if c.updated_at else None,
        })
    # Keep stable order — do NOT move reviewed items to the bottom!
    items.sort(key=lambda x: (x["platform"], x["screen"], x["key"]))
    return {"lang": lang, "total": len(items), "resolved": resolved, "items": items}


def get_all_review_summaries(db: Session) -> Dict[str, dict]:
    """Return `{lang: {total, resolved}}` for all languages (for header badges)."""
    rows = db.scalars(
        select(UiTextCheck).where(UiTextCheck.status.in_(("flagged", "keep", "resolved")))
    ).all()
    summary: Dict[str, dict] = {}
    for c in rows:
        bucket = summary.setdefault(c.lang, {"total": 0, "resolved": 0})
        bucket["total"] += 1
        if c.status in ("keep", "resolved"):
            bucket["resolved"] += 1
    return summary


def review_language_texts(db: Session, lang_code: str, lang_label: str) -> dict:
    """Delta-check `lang_code` against English using Gemini; reuse cached `ok`/`keep` results."""
    code = _clean_lang_code(lang_code)
    rows = db.scalars(select(UiText).where(UiText.lang.in_(("en", code)))).all()
    en_map: Dict[Tuple[str, str], UiText] = {}
    target_map: Dict[Tuple[str, str], UiText] = {}
    for r in rows:
        if r.lang == "en":
            en_map[(r.platform, r.key)] = r
        else:
            target_map[(r.platform, r.key)] = r

    existing_checks = {
        (c.platform, c.text_key): c
        for c in db.scalars(select(UiTextCheck).where(UiTextCheck.lang == code)).all()
    }

    to_check: List[dict] = []
    skipped = 0
    for pk, target_row in target_map.items():
        en_row = en_map.get(pk)
        en_val = (en_row.value if en_row else "") or ""
        target_val = target_row.value or ""
        if not target_val.strip() or _BRAND_OR_SYMBOL_RE.match(target_val.strip()):
            skipped += 1
            continue
        h = content_hash(en_val, target_val)
        prev = existing_checks.get(pk)
        # Skip unchanged rows (ok, keep, flagged, or resolved) — zero wasted LLM calls!
        if prev is not None and prev.content_hash == h:
            skipped += 1
            continue
        to_check.append({
            "id": f"{pk[0]}::{pk[1]}",
            "pk": pk,
            "hash": h,
            "en": en_val,
            "target": target_val,
        })

    settings = get_check_settings(db)
    flagged_results: Dict[str, dict] = {}
    total_to_check = len(to_check)
    _set_progress(code, 0, total_to_check)
    try:
        for start in range(0, total_to_check, REVIEW_BATCH_SIZE):
            batch = to_check[start : start + REVIEW_BATCH_SIZE]
            if settings["is_default_words"] and settings["is_default_prompt"]:
                flagged_results.update(call_review_batch(code, lang_label or code, batch))
            else:
                flagged_results.update(
                    call_review_batch(
                        code,
                        lang_label or code,
                        batch,
                        intl_words=settings["international_words"],
                        prompt_template=settings["prompt"],
                    )
                )
            _set_progress(code, min(start + len(batch), total_to_check), total_to_check)
    finally:
        _clear_progress(code)

    now = utcnow()
    for item in to_check:
        pk = item["pk"]
        res = flagged_results.get(item["id"])
        check = existing_checks.get(pk)
        if check is None:
            check = UiTextCheck(
                text_key=pk[1],
                platform=pk[0],
                lang=code,
                content_hash=item["hash"],
                updated_at=now,
            )
            db.add(check)
        check.content_hash = item["hash"]
        check.updated_at = now
        if res is not None:
            check.status = "flagged"
            check.note = res.get("note") or None
            check.suggestion = res.get("suggestion") or None
        else:
            check.status = "ok"
            check.note = None
            check.suggestion = None

    if to_check:
        db.commit()

    out = _review_items_for_lang(db, code)
    out["checked_count"] = len(to_check)
    out["skipped_count"] = skipped
    return out


def set_review_keep(db: Session, key: str, platform: str, lang: str, keep: bool) -> dict:
    """Toggle `keep` on a flagged review row (persisted in DB so next Check remembers it)."""
    code = _clean_lang_code(lang)
    check = db.scalar(
        select(UiTextCheck).where(
            UiTextCheck.text_key == key,
            UiTextCheck.platform == platform,
            UiTextCheck.lang == code,
        )
    )
    if check is None:
        raise ValueError("Review item not found")
    check.status = "keep" if keep else "flagged"
    if keep:
        # Clear AI comment permanently once reviewed so toggling off won't bring it back.
        check.note = None
        check.suggestion = None
    check.updated_at = utcnow()
    db.commit()
    return _review_items_for_lang(db, code)


def save_manual_review_edit(db: Session, key: str, platform: str, lang: str, value: str,
                            actor: Optional[str]) -> dict:
    """Save a manual edit made inside the Review modal, record history, and mark the row as 'resolved' (Reviewed)."""
    code = _clean_lang_code(lang)
    target_row = db.scalar(
        select(UiText).where(UiText.key == key, UiText.platform == platform, UiText.lang == code)
    )
    en_row = db.scalar(
        select(UiText).where(UiText.key == key, UiText.platform == platform, UiText.lang == "en")
    )
    if target_row is None:
        raise ValueError("Text item not found")

    new_val = value
    if target_row.max_length and len(new_val) > target_row.max_length:
        new_val = new_val[: target_row.max_length]

    if new_val != target_row.value:
        text_service._record_history(db, key, platform, code, target_row.value, actor)
        target_row.value = new_val
        target_row.updated_at = utcnow()
        target_row.updated_by = actor
        text_service._bump_version_db(db)
        text_service._sync_extension_settings_if_needed(db, {key})
        text_service.invalidate_cache()
        events.notify_all("texts")

    check = db.scalar(
        select(UiTextCheck).where(
            UiTextCheck.text_key == key,
            UiTextCheck.platform == platform,
            UiTextCheck.lang == code,
        )
    )
    if check is not None:
        en_val = (en_row.value or en_row.default_value) if en_row else ""
        check.content_hash = content_hash(en_val, new_val)
        check.status = "resolved"
        check.note = None
        check.suggestion = None
        check.updated_at = utcnow()
    db.commit()

    return {
        "value": new_val,
        "review": _review_items_for_lang(db, code),
    }


def translate_review_item(db: Session, key: str, platform: str, lang: str, lang_label: str,
                          actor: Optional[str]) -> dict:
    """Apply pre-computed AI suggestion if available (instant, free), else fallback to Gemini translate."""
    code = _clean_lang_code(lang)
    target_row = db.scalar(
        select(UiText).where(UiText.key == key, UiText.platform == platform, UiText.lang == code)
    )
    en_row = db.scalar(
        select(UiText).where(UiText.key == key, UiText.platform == platform, UiText.lang == "en")
    )
    if target_row is None or en_row is None:
        raise ValueError("Text item not found")

    check = db.scalar(
        select(UiTextCheck).where(
            UiTextCheck.text_key == key,
            UiTextCheck.platform == platform,
            UiTextCheck.lang == code,
        )
    )
    en_val = en_row.value or en_row.default_value
    translated = (check.suggestion or "").strip() if check else ""
    if not translated:
        item_id = f"{platform}::{key}"
        res = call_translate_batch(code, lang_label or code, [{"id": item_id, "en": en_val}])
        translated = res.get(item_id, "").strip()
    if not translated:
        raise RuntimeError("Translation returned empty text")

    if target_row.max_length and len(translated) > target_row.max_length:
        translated = translated[: target_row.max_length]

    if translated != target_row.value:
        text_service._record_history(db, key, platform, code, target_row.value, actor)
        target_row.value = translated
        target_row.updated_at = utcnow()
        target_row.updated_by = actor
        text_service._bump_version_db(db)
        text_service._sync_extension_settings_if_needed(db, {key})
        text_service.invalidate_cache()
        events.notify_all("texts")

    if check is not None:
        check.content_hash = content_hash(en_val, translated)
        check.status = "resolved"
        check.note = None
        check.suggestion = None
        check.updated_at = utcnow()
    db.commit()

    return {
        "value": translated,
        "review": _review_items_for_lang(db, code),
    }
