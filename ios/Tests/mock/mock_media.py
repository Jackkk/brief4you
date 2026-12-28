"""Mock of the player & chapters endpoints (player-chapters-contract.md v1.0), on top of mock_documents.Handler.

Links get thumbnail_url / duration_seconds / embeddable. Chapters, per video:
- zjkBMFhNj_g      → already made: creator chapters (GET done)
- aircAruvnKk      → none; POST waits 2 s then AI chapters
- wjZofJX0v4M      → no thumbnail, not embeddable; the first POST fails with 503 provider_unavailable,
                     the next one (Retry) makes AI chapters
- id with "pending"→ POST answers 202 pending; GET shows done 4 s later
- id with "nochap", or starting with "noembed" → POST answers unavailable (no_reliable_chapters)
- id with "limit"  → POST answers 429 daily_limit
Display settings: GET /api/display-settings (anyone), PUT/DELETE (admin). Chapter prompt: GET/PUT/DELETE
/api/chapter-prompt (admin). Everything is in memory; no provider is ever called.
"""
import threading
import time
from urllib.parse import urlparse

import mock_documents as documents_mock
from mock_server_v2 import LIBRARIES, ts

DURATIONS = {"zjkBMFhNj_g": 3588, "aircAruvnKk": 1107, "wjZofJX0v4M": 1622}
NO_THUMBNAIL = {"wjZofJX0v4M"}
NOT_EMBEDDABLE = {"wjZofJX0v4M"}

CREATOR = [(0, "Intro: Large Language Models"), (102, "LLM inference"), (304, "LLM training"),
           (868, "LLM dreams"), (1027, "How do they work?"), (1260, "Finetuning into an assistant"),
           (1755, "Summary so far"), (2009, "Appendix: scaling laws"), (2900, "LLM security")]
AI = {
    "en": [(0, "What a neuron holds"), (174, "Layers and the structure"), (402, "Edge detection example"),
           (650, "Weights and biases"), (900, "Matrix notation"), (1020, "Recap")],
    "fr": [(0, "Ce que contient un neurone"), (174, "Les couches et la structure"), (402, "Exemple : détecter les bords"),
           (650, "Poids et biais"), (900, "Notation matricielle"), (1020, "Récapitulatif")],
}
MESSAGES = {
    "provider_unavailable": ("The chapter service is temporarily unavailable. Please try again in a moment.",
                             "Le service de chapitres est momentanément indisponible. Réessayez dans un instant."),
    "daily_limit": ("You've reached today's limit of 20 new chapters. Try again tomorrow.",
                    "Vous avez atteint la limite de 20 nouveaux chapitres pour aujourd’hui. Réessayez demain."),
    "no_reliable_chapters": ("This video is too short or too unstructured for useful chapters.",
                             "Cette vidéo est trop courte ou pas assez structurée pour des chapitres utiles."),
    "not_a_video": ("Only YouTube videos have chapters.", "Seules les vidéos YouTube ont des chapitres."),
}

DEFAULT_DISPLAY = {"default_library_view": "thumbnails", "list_thumbnail_width": 120, "gallery_card_min_width": 280}
DISPLAY = dict(DEFAULT_DISPLAY, updated_at=None)
DEFAULT_CHAPTER_PROMPT = ("Split the video into 4 to 12 chapters that follow its structure. "
                          "Give each one a short, specific title in the language of the analysis.")
CHAPTER_PROMPT = {"instruction": DEFAULT_CHAPTER_PROMPT, "updated_at": None}
CHAPTERS = {}       # video_id → chapters object (shared by everyone, like the real cache)
FAILED_ONCE = set()
LOCK = threading.Lock()


def media_fields(link):
    vid = link.get("video_id")
    if not vid or link.get("source_type") == "pdf":
        return {"thumbnail_url": None, "duration_seconds": None, "embeddable": None}
    return {"thumbnail_url": None if vid in NO_THUMBNAIL else f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg",
            "duration_seconds": DURATIONS.get(vid),
            "embeddable": False if vid in NOT_EMBEDDABLE else True}


def chapters_object(link, status, source=None, items=(), code=None, message=None, retryable=False, lang="en"):
    return {"link_id": link["id"], "video_id": link["video_id"], "status": status, "source": source,
            "language": lang if status == "done" else None,
            "model": "gemini-3.5-flash-lite" if source == "ai" else None,
            "generated_at": ts() if status == "done" else None,
            "video_duration_seconds": DURATIONS.get(link["video_id"]),
            "chapters": [{"start_seconds": s, "title": t} for s, t in items],
            "message": message, "code": code, "retryable": retryable}


def stored(link, lang):
    vid = link["video_id"]
    if vid in CHAPTERS:
        saved = CHAPTERS[vid]
        if saved["status"] == "pending" and saved["_ready_at"] <= time.time():
            CHAPTERS[vid] = chapters_object(link, "done", "ai", AI[lang], lang=lang)
        return dict(CHAPTERS[vid], link_id=link["id"])
    if vid == "zjkBMFhNj_g":
        return chapters_object(link, "done", "creator", CREATOR, lang=lang)
    return chapters_object(link, "none")


def display_out():
    return dict(DISPLAY, thumbnail_aspect_ratio="16:9", defaults=DEFAULT_DISPLAY,
                is_default=DISPLAY["updated_at"] is None)


def prompt_out():
    return {"instruction": CHAPTER_PROMPT["instruction"], "default_instruction": DEFAULT_CHAPTER_PROMPT,
            "is_default": CHAPTER_PROMPT["updated_at"] is None, "updated_at": CHAPTER_PROMPT["updated_at"]}


class Handler(documents_mock.Handler):
    def _route(self, method):
        parsed = urlparse(self.path)
        parts = parsed.path.strip("/").split("/")
        is_chapters = parts[:2] == ["api", "links"] and len(parts) == 4 and parts[3] == "chapters"
        is_settings = parts in (["api", "display-settings"], ["api", "chapter-prompt"])
        if not (is_chapters or is_settings):
            return super()._route(method)
        user = self._user()
        if user is None:
            return self._send(401, {"detail": "Not authenticated"})
        fr = user["language"] == "fr"
        lang = user["language"]

        if parts == ["api", "display-settings"]:
            if method == "GET":
                return self._send(200, display_out())
            if not user["is_admin"]:
                return self._send(403, {"detail": "Admins only"})
            if method == "PUT":
                body = self._body()
                view = body.get("default_library_view", DISPLAY["default_library_view"])
                width = body.get("list_thumbnail_width", DISPLAY["list_thumbnail_width"])
                card = body.get("gallery_card_min_width", DISPLAY["gallery_card_min_width"])
                if view not in ("list", "thumbnails", "gallery") or not 60 <= width <= 200 or not 160 <= card <= 480:
                    return self._send(422, {"detail": "Value out of range"})
                DISPLAY.update(default_library_view=view, list_thumbnail_width=width,
                               gallery_card_min_width=card, updated_at=ts())
                return self._send(200, display_out())
            if method == "DELETE":
                DISPLAY.update(DEFAULT_DISPLAY, updated_at=None)
                return self._send(200, display_out())
            return self._send(405, {"detail": "Method not allowed"})

        if parts == ["api", "chapter-prompt"]:
            if not user["is_admin"]:
                return self._send(403, {"detail": "Admins only"})
            if method == "GET":
                return self._send(200, prompt_out())
            if method == "PUT":
                text = (self._body().get("instruction") or "").strip()
                if not text or len(text) > 4000:
                    return self._send(422, {"detail": "The instruction must be 1 to 4000 characters."})
                CHAPTER_PROMPT.update(instruction=text, updated_at=ts())
                return self._send(200, prompt_out())
            if method == "DELETE":
                CHAPTER_PROMPT.update(instruction=DEFAULT_CHAPTER_PROMPT, updated_at=None)
                return self._send(200, prompt_out())
            return self._send(405, {"detail": "Method not allowed"})

        link = next((l for l in LIBRARIES[user["id"]] if str(l["id"]) == parts[2]), None)
        if link is None:
            return self._send(404, {"detail": "Not found", "code": "not_found"})
        if not link.get("video_id") or link.get("source_type") == "pdf":
            en, fr_text = MESSAGES["not_a_video"]
            return self._send(409, {"detail": fr_text if fr else en, "code": "not_a_video"})
        vid = link["video_id"]
        if method == "GET":
            with LOCK:
                return self._send(200, stored(link, lang))
        if method != "POST":
            return self._send(405, {"detail": "Method not allowed"})

        with LOCK:
            current = stored(link, lang)
            if current["status"] in ("done", "unavailable") and "force=true" not in (parsed.query or ""):
                return self._send(200, current)
            if current["status"] == "pending":
                return self._send(202, current)
            if "limit" in vid:
                en, fr_text = MESSAGES["daily_limit"]
                return self._send(429, {"detail": fr_text if fr else en, "code": "daily_limit"})
            if "pending" in vid:
                CHAPTERS[vid] = dict(chapters_object(link, "pending"), _ready_at=time.time() + 4)
                return self._send(202, chapters_object(link, "pending"))
            if "nochap" in vid or vid.startswith("noembed"):
                en, fr_text = MESSAGES["no_reliable_chapters"]
                CHAPTERS[vid] = chapters_object(link, "unavailable", code="no_reliable_chapters",
                                                message=fr_text if fr else en)
                return self._send(200, CHAPTERS[vid])
            if vid in NOT_EMBEDDABLE and vid not in FAILED_ONCE:
                FAILED_ONCE.add(vid)
                en, fr_text = MESSAGES["provider_unavailable"]
                CHAPTERS[vid] = chapters_object(link, "error", code="provider_unavailable",
                                                message=fr_text if fr else en, retryable=True)
                return self._send(503, {"detail": fr_text if fr else en, "code": "provider_unavailable"})
        time.sleep(2)
        with LOCK:
            CHAPTERS[vid] = chapters_object(link, "done", "ai", AI[lang], lang=lang)
            return self._send(200, CHAPTERS[vid])


# Every link the mock sends gets the media fields.
_base_send = Handler._send


def _send(self, status, body=None, headers=None):
    def add(value):
        if isinstance(value, list):
            return [add(v) for v in value]
        if isinstance(value, dict):
            out = {k: add(v) for k, v in value.items()}
            if "analysis_status" in out and "url" in out and "id" in out:
                out.update(media_fields(out))
            return out
        return value
    return _base_send(self, status, add(body), headers)


Handler._send = _send


if __name__ == "__main__":
    import sys
    from mock_server_v2 import ThreadingHTTPServer
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
