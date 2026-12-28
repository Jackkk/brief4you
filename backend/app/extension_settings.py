"""Texts an admin can change in the Chrome extension (English and French)."""
import json
from typing import Optional

from sqlalchemy.orm import Session

from .models import AppMeta, utcnow

KEY = "extension_settings"
LANGUAGES = ("en", "fr")
LIMITS = {"podcast_started_text": 300, "open_link_label": 60, "about_pitch_text": 300}
DEFAULTS = {
    "podcast_started_text": {
        "en": "Your podcast is on its way. You can close this panel or look for another video.",
        "fr": "Votre podcast est en préparation. Vous pouvez fermer ce panneau ou chercher une autre vidéo.",
    },
    "open_link_label": {"en": "Open in Brief4you", "fr": "Ouvrir dans Brief4you"},
    "about_pitch_text": {
        "en": "Turn YouTube videos, articles, PDFs, and feeds into concise AI briefs and ready-to-listen podcasts.",
        "fr": "Transformez vos vidéos YouTube, articles, PDF et flux en résumés IA clairs et en podcasts prêts à écouter.",
    },
}


def _saved(db: Session) -> dict:
    row = db.get(AppMeta, KEY)
    try:
        data = json.loads(row.value) if row and row.value else {}
    except ValueError:
        data = {}
    return data if isinstance(data, dict) else {}


def _valid(values: dict) -> dict:
    """Only known texts, trimmed, not empty and not too long (anything else keeps the default)."""
    out = {}
    for key, limit in LIMITS.items():
        texts = values.get(key)
        if not isinstance(texts, dict):
            continue
        for lang in LANGUAGES:
            text = texts.get(lang)
            if isinstance(text, str) and text.strip() and len(text.strip()) <= limit:
                out.setdefault(key, {})[lang] = text.strip()
    return out


def get_settings(db: Session) -> dict:
    saved = _valid(_saved(db))
    current = {key: {**DEFAULTS[key], **saved.get(key, {})} for key in DEFAULTS}
    return {**current, "defaults": DEFAULTS, "limits": LIMITS, "is_default": current == DEFAULTS,
            "updated_at": _saved(db).get("updated_at")}


def set_settings(db: Session, changes: Optional[dict]) -> dict:
    """changes=None restores the defaults."""
    from .schemas import iso8601

    value = {} if changes is None else _valid(_saved(db))
    for key, texts in (changes or {}).items():
        for lang, text in (texts or {}).items():
            if key in LIMITS and lang in LANGUAGES and isinstance(text, str):
                if text.strip():
                    value.setdefault(key, {})[lang] = text.strip()[:LIMITS[key]]
                else:
                    value.get(key, {}).pop(lang, None)
    value["updated_at"] = iso8601(utcnow())
    row = db.get(AppMeta, KEY)
    if row is None:
        db.add(AppMeta(key=KEY, value=json.dumps(value)))
    else:
        row.value = json.dumps(value)
    db.commit()
    return get_settings(db)
