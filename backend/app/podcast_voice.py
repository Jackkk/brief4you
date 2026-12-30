"""Text-to-speech voice settings (admin-editable), speaking-rate calibration and safe text for the providers.

What a provider can be told besides the podcast text (checked in the official docs):
- Google Gemini TTS: a voice per speaker (`speech_config`) and an optional turn-level delivery `style`
  (`speech_metadata.style`, e.g. "calm, clear radio host"). The accent comes from the voice: Google lists
  regional voices (e.g. "fr-fr-podcaster-9", Paris French). There is no speed parameter.
- Fish Audio: a voice id (`reference_id`, one per speaker), `prosody.speed` and free-form directions written
  in square brackets inside the text (e.g. "[calm, warm narration]"), which are not read aloud. Fish has no
  separate instruction field. Its `language` setting only changes how numbers/dates are read, not the accent:
  the accent comes from the voice, so French needs a French voice.

Settings = built-in defaults, then any FISH_VOICE_* / GEMINI_TTS_VOICE_* environment variables, then what the
admin saved (table app_meta). Every podcast keeps a copy of the voices it was made with, so all its chunks
(and a retry) sound the same.
"""
import copy
import json
import re
import statistics
from typing import Dict, List, Optional, Tuple

import httpx
from sqlalchemy import select
from sqlalchemy.orm import Session

from .config import get_fish_voices, get_gemini_api_key, get_gemini_tts_voices
from .models import AppMeta, Podcast, utcnow

PROVIDERS = ("google", "fish")
LANGUAGES = ("fr", "en-GB", "en", "it", "nl-BE", "pt", "es-ES", "es-LA", "de", "sv", "pl")
ROLES = ("narrator", "A", "B")
SETTINGS_KEY = "podcast_tts_settings"
SETTINGS_UPDATED_KEY = "podcast_tts_settings_updated_at"

MAX_STYLE_CHARS = 120
MAX_LABEL_CHARS = 100
SPEED_MIN, SPEED_MAX = 0.5, 2.0
VOICE_ID_RE = re.compile(r"^[A-Za-z0-9_.\-]{1,100}$")
FISH_OFFICIAL_AUTHOR = "d8b0991f96b44e489422ca2ddf0bd31d"  # "Fish Official" account on fish.audio
FISH_API = "https://api.fish.audio"
GOOGLE_VOICES_URL = "https://generativelanguage.googleapis.com/v1beta/voices"
GOOGLE_LOCALES = {
    "fr": "fr-FR",
    "en-GB": "en-GB",
    "en": "en-US",
    "it": "it-IT",
    "nl-BE": "nl-BE",
    "pt": "pt-PT",
    "es-ES": "es-ES",
    "es-LA": "es-419",
    "de": "de-DE",
    "sv": "sv-SE",
    "pl": "pl-PL",
}
FISH_LOCALES = {
    "fr": "fr",
    "en-GB": "en",
    "en": "en",
    "it": "it",
    "nl-BE": "nl",
    "pt": "pt",
    "es-ES": "es",
    "es-LA": "es",
    "de": "de",
    "sv": "sv",
    "pl": "pl",
}
LOOKUP_TIMEOUT = 10


def _role(voice_id: str, label: str, style: str = "") -> dict:
    return {"voice_id": voice_id, "label": label, "style": style}


DEFAULTS: Dict[str, Dict[str, dict]] = {
    "google": {
        "en": {"roles": {"narrator": _role("Kore", "Kore (female, US English)"),
                         "A": _role("Kore", "Kore (female, US English)"),
                         "B": _role("Puck", "Puck (male, US English)")}, "speed": None},
        "en-GB": {"roles": {"narrator": _role("Aoede", "Aoede (female, British English)", "calm British radio narrator"),
                            "A": _role("Aoede", "Aoede (female, British English)", "warm British podcast host"),
                            "B": _role("Charon", "Charon (male, British English)", "clear British podcast co-host")}, "speed": None},
        "fr": {"roles": {"narrator": _role("fr-fr-podcaster-9", "Podcaster 9 (female, Paris French)"),
                         "A": _role("fr-fr-podcaster-9", "Podcaster 9 (female, Paris French)"),
                         "B": _role("fr-fr-podcaster-2", "Podcaster 2 (male, Paris French)")}, "speed": None},
        "it": {"roles": {"narrator": _role("Leda", "Leda (female, Italian)", "warm native Italian radio narrator"),
                         "A": _role("Leda", "Leda (female, Italian)", "clear native Italian podcast host"),
                         "B": _role("Orus", "Orus (male, Italian)", "engaging native Italian podcast co-host")}, "speed": None},
        "nl-BE": {"roles": {"narrator": _role("Despina", "Despina (female, Flemish)", "warm native Flemish Belgian Dutch narrator"),
                            "A": _role("Despina", "Despina (female, Flemish)", "clear native Flemish Belgian Dutch host"),
                            "B": _role("Schedar", "Schedar (male, Flemish)", "natural native Flemish Belgian Dutch co-host")}, "speed": None},
        "pt": {"roles": {"narrator": _role("Sulafat", "Sulafat (female, European Portuguese)", "warm European Portuguese radio narrator"),
                         "A": _role("Sulafat", "Sulafat (female, European Portuguese)", "clear European Portuguese podcast host"),
                         "B": _role("Gacrux", "Gacrux (male, European Portuguese)", "natural European Portuguese podcast co-host")}, "speed": None},
        "es-ES": {"roles": {"narrator": _role("Zephyr", "Zephyr (female, Castilian Spanish)", "clear Castilian Spain radio narrator"),
                            "A": _role("Zephyr", "Zephyr (female, Castilian Spanish)", "warm Castilian Spain podcast host"),
                            "B": _role("Fenrir", "Fenrir (male, Castilian Spanish)", "engaging Castilian Spain podcast co-host")}, "speed": None},
        "es-LA": {"roles": {"narrator": _role("Callirrhoe", "Callirrhoe (female, South American Spanish)", "warm South American Spanish narrator"),
                            "A": _role("Callirrhoe", "Callirrhoe (female, South American Spanish)", "natural South American Spanish host"),
                            "B": _role("Alnilam", "Alnilam (male, South American Spanish)", "clear South American Spanish co-host")}, "speed": None},
        "de": {"roles": {"narrator": _role("Erinome", "Erinome (female, German)", "calm native German radio narrator"),
                         "A": _role("Erinome", "Erinome (female, German)", "clear native German podcast host"),
                         "B": _role("Achird", "Achird (male, German)", "friendly native German podcast co-host")}, "speed": None},
        "sv": {"roles": {"narrator": _role("Vindemiatrix", "Vindemiatrix (female, Swedish)", "calm native Swedish radio narrator"),
                         "A": _role("Vindemiatrix", "Vindemiatrix (female, Swedish)", "warm native Swedish podcast host"),
                         "B": _role("Iapetus", "Iapetus (male, Swedish)", "clear native Swedish podcast co-host")}, "speed": None},
        "pl": {"roles": {"narrator": _role("Pulcherrima", "Pulcherrima (female, Polish)", "clear native Polish radio narrator"),
                         "A": _role("Pulcherrima", "Pulcherrima (female, Polish)", "warm native Polish podcast host"),
                         "B": _role("Umbriel", "Umbriel (male, Polish)", "engaging native Polish podcast co-host")}, "speed": None},
    },
    "fish": {
        "en": {"roles": {"narrator": _role("933563129e564b19a115bedd57b7406a", "Sarah (Fish Official, English US)"),
                         "A": _role("9a9cf47702da476aa4629e2506d4a857", "Hannah (Fish Official, English US)"),
                         "B": _role("536d3a5e000945adb7038665781a4aca", "Ethan (Fish Official, English US)")},
               "speed": 1.0},
        "en-GB": {"roles": {"narrator": _role("0efe38923c0b445ab09382e851ae1e30", "Sophia (Fish Official, British English)"),
                            "A": _role("8abfa9ebd4c24a3399b68c3cdac8c7b5", "Freya (Fish Official, British English)"),
                            "B": _role("08b4100b4c3747fe84ed8b57d26a95ba", "James (Fish Official, British English)")},
                  "speed": 1.0},
        "fr": {"roles": {"narrator": _role("bdfbdcb27253419ba7e0746af7a154f8", "Clémence (Fish Official, French)"),
                         "A": _role("bdfbdcb27253419ba7e0746af7a154f8", "Clémence (Fish Official, French)"),
                         "B": _role("525318fedcca4948acb906f2f3a9af0d", "Mathieu (Fish Official, French)")},
               "speed": 1.0},
        "it": {"roles": {"narrator": _role("ef02f46e6a7540759f9d767d7e22c2e5", "Chiara (Fish Official, Italian)"),
                         "A": _role("ef02f46e6a7540759f9d767d7e22c2e5", "Chiara (Fish Official, Italian)"),
                         "B": _role("59ac2b0ad66641b5ab4666d3ed89e5d4", "Lorenzo (Fish Official, Italian)")},
               "speed": 1.0},
        "nl-BE": {"roles": {"narrator": _role("f04252977808440d9c49e1272ae990b3", "Marie (Fish Official, Flemish)"),
                            "A": _role("f04252977808440d9c49e1272ae990b3", "Marie (Fish Official, Flemish)"),
                            "B": _role("a607de24d1db4d59ae60c590480e9e8c", "Wout (Fish Official, Flemish)")},
                  "speed": 1.0},
        "pt": {"roles": {"narrator": _role("5f2350f72d864ba0915668843dd1a584", "Matilde (Fish Official, European Portuguese)"),
                         "A": _role("5f2350f72d864ba0915668843dd1a584", "Matilde (Fish Official, European Portuguese)"),
                         "B": _role("909c4658af7b4bae88b6c75e812aa340", "Diogo (Fish Official, European Portuguese)")},
               "speed": 1.0},
        "es-ES": {"roles": {"narrator": _role("3f065d660212478a9c697fa965b4d098", "Carmen (Fish Official, Spain Spanish)"),
                            "A": _role("1a04ca70dd504f63bdf314066bab8ffb", "Alba (Fish Official, Spain Spanish)"),
                            "B": _role("b8623413606443d5b15cdb4c35ad3c9a", "Javier (Fish Official, Spain Spanish)")},
                  "speed": 1.0},
        "es-LA": {"roles": {"narrator": _role("fb9d5855f185451983404deb10788ad4", "Isabela (Fish Official, South America Spanish)"),
                            "A": _role("fb9d5855f185451983404deb10788ad4", "Isabela (Fish Official, South America Spanish)"),
                            "B": _role("de3042eb048a4d37baf2e61d10183e23", "Julián (Fish Official, South America Spanish)")},
                  "speed": 1.0},
        "de": {"roles": {"narrator": _role("3937b44b604249f18b94913daef94043", "Lena (Fish Official, German)"),
                         "A": _role("b5b77e8422b948efbf13be1e567a406c", "Amelie (Fish Official, German)"),
                         "B": _role("164f91694aef42509dc9ba1b7f8e2c7e", "Markus (Fish Official, German)")},
               "speed": 1.0},
        "sv": {"roles": {"narrator": _role("7e3f8c2db5f2441aa3f274ca08bc0c7a", "Alva (Fish Official, Swedish)"),
                         "A": _role("706dbaa9935a42f397ad79ea558c1da2", "Astrid (Fish Official, Swedish)"),
                         "B": _role("5e94b0eea21241e3a5cb11d22f2a3c91", "Henrik (Fish Official, Swedish)")},
               "speed": 1.0},
        "pl": {"roles": {"narrator": _role("ebd78f5f61154a2b9586d78e1ce03650", "Zuzanna (Fish Official, Polish)"),
                         "A": _role("33a289e68cbb47be95f0f8311c5fc5b5", "Zofia (Fish Official, Polish)"),
                         "B": _role("8075530f39304733bf7ef4aa3a343ca0", "Marek (Fish Official, Polish)")},
               "speed": 1.0},
    },
}

# Voices used before these settings existed (podcasts made then are retried with exactly the same voices).
LEGACY_VOICES = {
    "google": {"narrator": "Kore", "A": "Kore", "B": "Puck"},
    "fish": {"narrator": "", "A": "9a9cf47702da476aa4629e2506d4a857", "B": "ca3007f96ae7499ab87d27ea3599956a"},
}

# Words per minute actually spoken at speed 1.0 (measured on finished podcasts; refined automatically below).
DEFAULT_RATES = {
    "google": {
        "en": {"narrator": 160, "two_hosts": 160},
        "en-GB": {"narrator": 160, "two_hosts": 160},
        "fr": {"narrator": 160, "two_hosts": 160},
        "it": {"narrator": 160, "two_hosts": 165},
        "nl-BE": {"narrator": 155, "two_hosts": 160},
        "pt": {"narrator": 155, "two_hosts": 160},
        "es-ES": {"narrator": 165, "two_hosts": 170},
        "es-LA": {"narrator": 160, "two_hosts": 165},
        "de": {"narrator": 145, "two_hosts": 150},
        "sv": {"narrator": 150, "two_hosts": 155},
        "pl": {"narrator": 145, "two_hosts": 150},
    },
    "fish": {
        "en": {"narrator": 165, "two_hosts": 175},
        "en-GB": {"narrator": 165, "two_hosts": 175},
        "fr": {"narrator": 170, "two_hosts": 185},
        "it": {"narrator": 165, "two_hosts": 175},
        "nl-BE": {"narrator": 160, "two_hosts": 170},
        "pt": {"narrator": 160, "two_hosts": 170},
        "es-ES": {"narrator": 170, "two_hosts": 180},
        "es-LA": {"narrator": 165, "two_hosts": 175},
        "de": {"narrator": 150, "two_hosts": 160},
        "sv": {"narrator": 155, "two_hosts": 165},
        "pl": {"narrator": 150, "two_hosts": 160},
    },
}
RATE_MIN, RATE_MAX = 110, 220
RATE_SAMPLES = 5

NOTES = {
    "google": "Gemini TTS receives: the voice of each speaker and, if you fill it in, a short delivery style "
              "(e.g. 'calm, clear radio host'). The accent comes from the voice: pick a voice of the language "
              "(French: 'fr-fr-…'). Don't describe age, gender or accent in the style; keep it short. "
              "Google has no speed setting.",
    "fish": "Fish Audio receives: the voice id of each speaker, the speed (prosody) and your direction written "
            "in [square brackets] before each paragraph or turn (not read aloud). Fish has no separate prompt "
            "field. Its 'language' setting only changes how numbers are read; the accent comes from the voice, "
            "so use a French voice for French. Prefer 'Fish Official' voices: the public library also contains "
            "clones of real people, which must not be used to imitate them.",
}


# ---------- Sanitising (admin text and script text) ----------

def clean_style(text: Optional[str]) -> str:
    """A direction can't contain the characters providers use for tags/markup."""
    text = re.sub(r"[\[\]<>|{}]", " ", text or "")
    return re.sub(r"\s+", " ", text).strip()[:MAX_STYLE_CHARS]


def clean_spoken(text: str) -> str:
    """The script comes from untrusted videos: it can't contain provider control tags ([…] directions,
    <…> tags, |…| reactions, <|speaker:n|> markers). Brackets become parentheses; < > | are removed."""
    text = text.replace("[", "(").replace("]", ")").replace("{", "(").replace("}", ")")
    text = re.sub(r"[<>|]", " ", text)
    return re.sub(r"\s+", " ", text).strip()


# ---------- Settings ----------

def _env_voice_languages(voice_id: str) -> Tuple[str, ...]:
    """Only override the language matching a regional voice id prefix, or English by default."""
    low = voice_id.lower()
    for lang in LANGUAGES:
        prefix = lang.lower()
        if low.startswith(prefix + "-"):
            return (lang,)
    for prefix, lang in (("fr-", "fr"), ("es-es-", "es-ES"), ("es-mx-", "es-LA"), ("es-419-", "es-LA"),
                         ("en-gb-", "en-GB"), ("en-us-", "en"), ("de-", "de"), ("it-", "it"),
                         ("pt-", "pt"), ("nl-be-", "nl-BE"), ("sv-", "sv"), ("pl-", "pl")):
        if low.startswith(prefix):
            return (lang,)
    return ("en",)


def _env_defaults() -> dict:
    """Built-in defaults, with voice env vars scoped to their matching language (never bleeding across locales)."""
    out = copy.deepcopy(DEFAULTS)
    for provider, env in (("google", get_gemini_tts_voices()), ("fish", get_fish_voices())):
        for role, voice_id in env.items():
            if voice_id:
                for language in _env_voice_languages(voice_id):
                    if language in out[provider]:
                        out[provider][language]["roles"][role] = _role(voice_id, f"{voice_id} (environment variable)")
    return out


def _stored(db: Session) -> dict:
    row = db.get(AppMeta, SETTINGS_KEY)
    if row is None or not row.value.strip():
        return {}
    try:
        data = json.loads(row.value)
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def _merge(base: dict, saved: dict) -> dict:
    out = copy.deepcopy(base)
    for provider in PROVIDERS:
        for language in LANGUAGES:
            entry = (saved.get(provider) or {}).get(language) or {}
            target = out[provider][language]
            for role in ROLES:
                value = (entry.get("roles") or {}).get(role)
                if isinstance(value, dict) and value.get("voice_id"):
                    target["roles"][role] = _role(str(value["voice_id"]), str(value.get("label") or "")[:MAX_LABEL_CHARS],
                                                  clean_style(value.get("style")))
            if provider == "fish" and entry.get("speed") is not None:
                target["speed"] = float(entry["speed"])
    return out


def effective(db: Session) -> dict:
    return _merge(_env_defaults(), _stored(db))


def validate_entry(provider: str, entry: dict) -> dict:
    """Shape check of one provider/language entry (raises ValueError with the field name)."""
    roles = {}
    for role in ROLES:
        value = (entry.get("roles") or {}).get(role)
        if value is None:
            continue
        voice_id = str(value.get("voice_id") or "").strip()
        if not VOICE_ID_RE.match(voice_id):
            raise ValueError(f"roles.{role}.voice_id")
        roles[role] = _role(voice_id, str(value.get("label") or voice_id).strip()[:MAX_LABEL_CHARS],
                            clean_style(value.get("style")))
    out = {"roles": roles}
    if provider == "fish" and entry.get("speed") is not None:
        speed = float(entry["speed"])
        if not SPEED_MIN <= speed <= SPEED_MAX:
            raise ValueError("speed")
        out["speed"] = round(speed, 2)
    return out


def save(db: Session, changes: Dict[str, Dict[str, dict]]) -> None:
    """Stores validated entries (only the provider/language/roles given are changed)."""
    stored = _stored(db)
    for provider, languages in changes.items():
        for language, entry in languages.items():
            current = stored.setdefault(provider, {}).setdefault(language, {})
            current.setdefault("roles", {}).update(entry.get("roles") or {})
            if "speed" in entry:
                current["speed"] = entry["speed"]
    _write(db, stored)


def reset(db: Session, provider: Optional[str] = None, language: Optional[str] = None) -> None:
    stored = _stored(db)
    if provider is None:
        stored = {}
    elif language is None:
        stored.pop(provider, None)
    else:
        (stored.get(provider) or {}).pop(language, None)
    _write(db, stored)


def _write(db: Session, stored: dict) -> None:
    from .schemas import iso8601

    for key, value in ((SETTINGS_KEY, json.dumps(stored)), (SETTINGS_UPDATED_KEY, iso8601(utcnow()))):
        row = db.get(AppMeta, key)
        if row is None:
            db.add(AppMeta(key=key, value=value))
        else:
            row.value = value
    db.commit()


def updated_at(db: Session) -> Optional[str]:
    row = db.get(AppMeta, SETTINGS_UPDATED_KEY)
    return row.value if row else None


# ---------- Snapshot kept on each podcast ----------

def snapshot(settings: dict, provider: str, language: str, style: str, names: Dict[str, str]) -> dict:
    """{provider, language, speed, roles: [{role, name, voice_id, label, style}]}."""
    entry = settings[provider][language if language in LANGUAGES else "en"]
    if style == "two_hosts":
        roles = [{"role": r, "name": names[r], **entry["roles"][r]} for r in ("A", "B")]
    else:
        roles = [{"role": "narrator", "name": names["A"], **entry["roles"]["narrator"]}]
    return {"provider": provider, "language": language,
            "speed": entry.get("speed") if provider == "fish" else None, "roles": roles}


def legacy_snapshot(provider: str, language: str, style: str, names: Dict[str, str]) -> dict:
    """The voices used before v1.3 (environment variable or old default; no style, no speed)."""
    env = get_fish_voices() if provider == "fish" else get_gemini_tts_voices()
    voices = {role: env.get(role) or LEGACY_VOICES[provider][role] for role in ROLES}
    roles = [("A", "A"), ("B", "B")] if style == "two_hosts" else [("narrator", "A")]
    return {"provider": provider, "language": language, "speed": None, "legacy": True,
            "roles": [{"role": role, "name": names[name_key], "voice_id": voices[role], "label": voices[role],
                       "style": ""} for role, name_key in roles]}


def role_map(voices: dict) -> Dict[str, dict]:
    return {r["role"]: r for r in voices["roles"]}


# ---------- Speaking rate ----------

def measured_rate(p: Podcast) -> Optional[float]:
    """Words per minute of a finished podcast at speed 1.0 (None if it can't be measured)."""
    if not p.script or not p.audio_duration or p.audio_duration < 30:
        return None
    words = sum(len(s["text"].split()) for s in p.script.get("segments") or [])
    speed = (p.tts_settings or {}).get("speed") or 1.0
    return words / (p.audio_duration / 60) / speed if words else None


def planned_rate(db: Session, provider: str, language: str, style: str, speed: Optional[float]) -> int:
    """Words per minute to plan with: median of recent measured podcasts (plus the default while there are
    fewer than 3), times the speed setting, kept within RATE_MIN..RATE_MAX."""
    rows = db.scalars(select(Podcast).where(
        Podcast.status == "done", Podcast.provider == provider, Podcast.language == language,
        Podcast.style == style).order_by(Podcast.completed_at.desc(), Podcast.id.desc()).limit(RATE_SAMPLES)).all()
    samples = [r for r in (measured_rate(p) for p in rows) if r]
    default = DEFAULT_RATES.get(provider, DEFAULT_RATES["google"]).get(language, DEFAULT_RATES["google"]["en"])[style]
    if len(samples) < 3:
        samples.append(default)
    rate = statistics.median(samples) * (speed or 1.0)
    return int(round(min(RATE_MAX, max(RATE_MIN, rate))))


# ---------- Voice lookup (free provider listings) ----------

class LookupUnavailable(Exception):
    """The provider's voice listing could not be reached."""


def list_voices(provider: str, language: str, query: str = "", official: bool = False) -> List[dict]:
    if provider == "fish":
        params = {"page_size": 30, "sort_by": "score", "language": FISH_LOCALES.get(language, language)}
        if query:
            params["title"] = query
        if official:
            params["author_id"] = FISH_OFFICIAL_AUTHOR
        try:
            response = httpx.get(f"{FISH_API}/model", params=params, timeout=LOOKUP_TIMEOUT)
            response.raise_for_status()
            items = response.json().get("items") or []
        except (httpx.HTTPError, ValueError):
            raise LookupUnavailable() from None
        return [_fish_voice(item) for item in items]
    key = get_gemini_api_key()
    if not key:
        raise LookupUnavailable()
    try:
        response = httpx.get(GOOGLE_VOICES_URL, params={"language_code": GOOGLE_LOCALES.get(language, language),
                                                        "page_size": 1000},
                             headers={"x-goog-api-key": key}, timeout=LOOKUP_TIMEOUT)
        response.raise_for_status()
        items = response.json().get("voices") or []
    except (httpx.HTTPError, ValueError):
        raise LookupUnavailable() from None
    voices = [_google_voice(item) for item in items]
    if query:
        q = query.lower()
        voices = [v for v in voices if q in (v["name"] + " " + v["description"] + " " + v["id"]).lower()]
    return voices


def _fish_voice(item: dict) -> dict:
    tags = item.get("tags") or []
    author = item.get("author") or {}
    samples = item.get("samples") or []
    return {"id": item.get("_id"), "name": item.get("title") or "", "languages": item.get("languages") or [],
            "gender": next((t for t in tags if t in ("male", "female")), None),
            "description": (item.get("description") or "")[:300], "author": author.get("nickname"),
            "official": author.get("_id") == FISH_OFFICIAL_AUTHOR,
            "sample_url": samples[0].get("audio") if samples else None}


def _google_voice(item: dict) -> dict:
    voice_id = item.get("id") or ""
    # The 30 classic voices are written with a capital letter in Google's examples ("Kore").
    usable_id = item.get("display_name") if "-" not in voice_id and item.get("display_name") else voice_id
    details = ", ".join(x for x in (item.get("gender"), item.get("accent"), item.get("persona")) if x)
    return {"id": usable_id, "name": item.get("display_name") or voice_id,
            "languages": [item.get("language_code")] if item.get("language_code") else [],
            "gender": item.get("gender"), "description": f"{details}. {item.get('description') or ''}".strip(" ."),
            "author": "Google", "official": True, "sample_url": None}


def voice_exists(provider: str, voice_id: str) -> bool:
    """Raises LookupUnavailable when the provider can't be asked."""
    if provider == "fish":
        try:
            response = httpx.get(f"{FISH_API}/model/{voice_id}", timeout=LOOKUP_TIMEOUT)
        except httpx.HTTPError:
            raise LookupUnavailable() from None
        if response.status_code in (400, 404):
            return False
        if response.status_code >= 300:
            raise LookupUnavailable()
        return True
    key = get_gemini_api_key()
    if not key:
        raise LookupUnavailable()
    wanted = voice_id.lower()
    token = None
    for _ in range(20):
        params = {"page_size": 1000}
        if token:
            params["page_token"] = token
        try:
            response = httpx.get(GOOGLE_VOICES_URL, params=params, headers={"x-goog-api-key": key},
                                 timeout=LOOKUP_TIMEOUT)
            response.raise_for_status()
            data = response.json()
        except (httpx.HTTPError, ValueError):
            raise LookupUnavailable() from None
        if any((v.get("id") or "").lower() == wanted for v in data.get("voices") or []):
            return True
        token = data.get("nextPageToken") or data.get("next_page_token")
        if not token:
            return False
    return False


def for_podcast(p: Podcast) -> dict:
    """The voices of this podcast: its snapshot, or the old voices for podcasts made before snapshots."""
    if p.tts_settings:
        return p.tts_settings
    from .podcast_script import speakers

    names = (p.script or {}).get("speakers") or speakers(p.style, p.language)
    return legacy_snapshot(p.provider, p.language, p.style, names)
