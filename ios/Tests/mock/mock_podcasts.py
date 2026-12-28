"""Mock of the podcast endpoints (podcast-api-contract.md v1), added on top of mock_server.Handler.

A podcast moves through its stages with time (queued 1 s → script 2 s → audio 3 s → assembling 1 s → done).
Test switches, from the project's name:
- "fail"   → the job ends with error provider_timeout (retryable, may_recharge): retry needs
             accept_possible_recharge, then it completes.
- "budget" → estimate: can_generate false, budget_exhausted; create: 402.
- "thin"   → v1.3 length: the estimate warns thin_sources and the podcast comes out short.
Sources that aren't usable (no analysis) → estimate missing_sources, create 422. One active podcast per user (409).
v1.3 admin voice settings (/api/podcast-tts-settings, /api/podcast-voices) are kept in memory; the
reported length is simulated (the mock audio itself is only a few seconds long).
No real provider is ever called: the audio is a short MP3 made locally with `say` + `lame`.
"""
import copy
import os
import subprocess
from urllib.parse import parse_qs, urlparse
import tempfile
import time

import mock_server as projects_mock
from mock_server_v2 import LIBRARIES, ts

PODCASTS = {}            # user id -> [podcast dict (internal)]
NEXT_PODCAST_ID = [500]
STAGES = [("queued", 1.0), ("script", 2.0), ("audio", 3.0), ("assembling", 1.0)]
DEFAULT_PROMPT = "Write a lively, accurate podcast script from the analyses below. Cite each video by its title."
PODCAST_PROMPT = {"instruction": DEFAULT_PROMPT, "updated_at": None}
BUDGET = {"month": "2026-12", "cap_usd": 50.0, "spent_usd": 6.4, "reserved_usd": 0.0}

# --- v1.3 voice settings -------------------------------------------------------------------------
PROVIDER_VOICES = {
    "google": [
        {"id": "Kore", "name": "Kore", "languages": ["en", "fr"], "gender": "female",
         "description": "Firm, clear", "author": "Google", "official": True, "sample_url": None},
        {"id": "Puck", "name": "Puck", "languages": ["en", "fr"], "gender": "male",
         "description": "Upbeat", "author": "Google", "official": True, "sample_url": None},
        {"id": "Charon", "name": "Charon", "languages": ["en", "fr"], "gender": "male",
         "description": "Informative", "author": "Google", "official": True, "sample_url": None},
        {"id": "Aoede", "name": "Aoede", "languages": ["en", "fr"], "gender": "female",
         "description": "Breezy", "author": "Google", "official": True, "sample_url": None},
    ],
    "fish": [
        {"id": "f1c2a7e0b3d94c5e8a6b7c8d9e0f1a2b", "name": "Clémence (Fish Official)", "languages": ["fr"],
         "gender": "female", "description": "Voix française posée, accent parisien.", "author": "Fish Audio",
         "official": True, "sample_url": None},
        {"id": "a9b8c7d6e5f44a3b2c1d0e9f8a7b6c5d", "name": "Thomas (Fish Official)", "languages": ["fr"],
         "gender": "male", "description": "Voix française chaleureuse.", "author": "Fish Audio",
         "official": True, "sample_url": None},
        {"id": "c3d4e5f6a7b84c9d0e1f2a3b4c5d6e7f", "name": "Camille", "languages": ["fr", "en"],
         "gender": "female", "description": "Community voice, bilingual.", "author": "camille_voix",
         "official": False, "sample_url": None},
        {"id": "e58b0d7efca34eb38d5c4985e378abcb", "name": "Emma (Fish Official)", "languages": ["en"],
         "gender": "female", "description": "Warm American narrator.", "author": "Fish Audio",
         "official": True, "sample_url": None},
        {"id": "b2c3d4e5f6a74b8c9d0e1f2a3b4c5d6e", "name": "James (Fish Official)", "languages": ["en"],
         "gender": "male", "description": "British documentary voice.", "author": "Fish Audio",
         "official": True, "sample_url": None},
    ],
}


def _role(voice_id, label, style):
    return {"voice_id": voice_id, "label": label, "style": style}


TTS_DEFAULTS = {
    "google": {
        "en": {"roles": {"narrator": _role("Kore", "Kore", "Read like a warm, clear radio host."),
                         "A": _role("Puck", "Puck", "Curious and upbeat."),
                         "B": _role("Kore", "Kore", "Calm expert, clear explanations.")}, "speed": None},
        "fr": {"roles": {"narrator": _role("Kore", "Kore", "Native French speaker, warm radio voice."),
                         "A": _role("Puck", "Puck", "Native French speaker, curious and lively."),
                         "B": _role("Kore", "Kore", "Native French speaker, calm expert.")}, "speed": None},
    },
    "fish": {
        "en": {"roles": {"narrator": _role("e58b0d7efca34eb38d5c4985e378abcb", "Emma (Fish Official)", "warm"),
                         "A": _role("e58b0d7efca34eb38d5c4985e378abcb", "Emma (Fish Official)", "cheerful"),
                         "B": _role("b2c3d4e5f6a74b8c9d0e1f2a3b4c5d6e", "James (Fish Official)", "calm")},
               "speed": 1.0},
        "fr": {"roles": {"narrator": _role("f1c2a7e0b3d94c5e8a6b7c8d9e0f1a2b", "Clémence (Fish Official)", "calme"),
                         "A": _role("f1c2a7e0b3d94c5e8a6b7c8d9e0f1a2b", "Clémence (Fish Official)", "enjouée"),
                         "B": _role("a9b8c7d6e5f44a3b2c1d0e9f8a7b6c5d", "Thomas (Fish Official)", "posé")},
               "speed": 1.0},
    },
}
TTS_SETTINGS = {"settings": copy.deepcopy(TTS_DEFAULTS), "updated_at": None}
RATES = {"google": {"en": {"narrator": 160, "two_hosts": 165}, "fr": {"narrator": 165, "two_hosts": 170}},
         "fish": {"en": {"narrator": 170, "two_hosts": 175}, "fr": {"narrator": 180, "two_hosts": 185}}}
TTS_NOTES = {
    "google": ["Gemini reads the style as plain-language direction; the language comes from the script."],
    "fish": ["The accent comes from the voice, not from the language: choose a voice recorded in that language.",
             "Speed is Fish Audio prosody.speed (1 = the voice's normal pace)."],
}
SOURCE_WORDS_PER_VIDEO = 1200


def tts_previews():
    out = {}
    for provider, languages in TTS_SETTINGS["settings"].items():
        for language, conf in languages.items():
            roles = conf["roles"]
            if provider == "google":
                one = {"model": "gemini-3.8-flash-tts", "contents": "{script text}",
                       "speech_config": {"voice_config": {"prebuilt_voice_config": {"voice_name": roles["narrator"]["voice_id"]}}},
                       "speech_metadata": {"style": roles["narrator"]["style"]}}
                two = {"model": "gemini-3.8-flash-tts", "contents": "{script text}",
                       "speech_config": {"multi_speaker_voice_config": {"speaker_voice_configs": [
                           {"speaker": r, "voice_config": {"prebuilt_voice_config": {"voice_name": roles[r]["voice_id"]}}}
                           for r in ("A", "B")]}},
                       "speech_metadata": {"style": {r: roles[r]["style"] for r in ("A", "B")}}}
            else:
                def fish(role):
                    style = roles[role]["style"]
                    return {"model": "s1", "reference_id": roles[role]["voice_id"],
                            "text": (f"[{style}] " if style else "") + "{script text}",
                            "prosody": {"speed": conf.get("speed") or 1.0}, "format": "mp3", "latency": "normal"}
                one = fish("narrator")
                two = {"per_line": {"A": fish("A"), "B": fish("B")}}
            out.setdefault(provider, {})[language] = {"narrator": one, "two_hosts": two}
    return out


def tts_out():
    return {"settings": TTS_SETTINGS["settings"], "defaults": TTS_DEFAULTS, "updated_at": TTS_SETTINGS["updated_at"],
            "previews": tts_previews(), "rates": RATES, "notes": TTS_NOTES}


def voices_snapshot(provider, language, style):
    conf = TTS_SETTINGS["settings"][provider][language]
    names = {"narrator": "Narrator", "A": "Host A", "B": "Host B"}
    roles = ["narrator"] if style == "narrator" else ["A", "B"]
    return {"provider": provider, "language": language, "speed": conf.get("speed") if provider == "fish" else None,
            "roles": [{"role": r, "name": names[r], "voice_id": conf["roles"][r]["voice_id"],
                       "label": conf["roles"][r]["label"], "direction": conf["roles"][r]["style"]} for r in roles]}


def usable(link):
    """Whether a source can feed the script (mock_documents also accepts PDFs with text)."""
    return bool(link.get("analysis"))


def source_kind(link):
    return "video" if link.get("video_id") else "web"


def length_plan(body, links):
    wpm = RATES[body["provider"]][body.get("language") or "en"][body["style"]]
    target_words = int(body["duration_minutes"]) * wpm
    usable_links = [l for l in links if usable(l)]
    per_video = 250 if any("thin" in (p or "").lower() for p in [body.get("_project_name")]) else SOURCE_WORDS_PER_VIDEO
    return wpm, target_words, per_video * len(usable_links)


def length_message(reasons, minutes, fr):
    if "thin_sources" in reasons:
        return (f"Les vidéos ne contenaient pas assez de matière pour {minutes} minutes sans inventer de contenu."
                if fr else f"Sources were too thin for {minutes} minutes without inventing content.")
    return ("Le script est plus court que prévu." if fr else "The script came out shorter than planned.")


def _make_audio():
    path = os.path.join(tempfile.gettempdir(), "brief4you-mock-podcast.mp3")
    if not os.path.exists(path):
        aiff = path.replace(".mp3", ".aiff")
        subprocess.run(["say", "-o", aiff, "Welcome to your podcast about large language models. "
                        "Today we look at how they learn, and why good prompts matter."], check=True)
        subprocess.run(["lame", "--quiet", "-m", "m", "-b", "64", "--resample", "24", aiff, path], check=True)
        os.remove(aiff)
    with open(path, "rb") as f:
        return f.read()


AUDIO = _make_audio()


def budget_out(user):
    remaining = round(BUDGET["cap_usd"] - BUDGET["spent_usd"] - BUDGET["reserved_usd"], 6)
    note = ("Estimations au prix catalogue, pas une facture." if user["language"] == "fr"
            else "Estimates at list prices, not an invoice.")
    return dict(BUDGET, remaining_usd=remaining, note=note)


def estimated_max(body):
    per_minute = 0.08 if body.get("provider") == "google" else 0.11
    return round(per_minute * int(body.get("duration_minutes") or 10) + 0.02, 6)


def stage_of(podcast):
    """Advances a podcast with time; returns nothing, updates the dict."""
    if podcast["status"] in ("done", "error"):
        return
    elapsed = time.time() - podcast["started"]
    for name, length in STAGES:
        if elapsed < length:
            podcast["status"] = "queued" if name == "queued" else "running"
            podcast["stage"] = name
            done = sum(l for _, l in STAGES[:STAGES.index((name, length))]) + elapsed
            podcast["progress"] = {"percent": min(99, int(done / sum(l for _, l in STAGES) * 100)),
                                   "completed_chunks": 2 if name == "audio" and elapsed > 1.5 else 0,
                                   "total_chunks": 4}
            return
        elapsed -= length
    if podcast["fail_once"]:
        podcast["fail_once"] = False
        podcast.update(status="error", stage="audio", updated_at=ts())
        name = "Google" if podcast["provider"] == "google" else "Fish Audio"
        message = (f"{name} n’a pas répondu à temps." if podcast["language"] == "fr"
                   else f"{name} didn't answer in time.")
        podcast["error"] = {"code": "provider_timeout", "message": message, "retryable": True, "may_recharge": True}
        podcast["cost"].update(usage_based_usd=0.12, charged_to_budget_usd=podcast["cost"]["estimated_max_usd"],
                               uncertain=True)
        return
    podcast.update(status="done", stage="done", completed_at=ts(), updated_at=ts(), error=None,
                   progress={"percent": 100, "completed_chunks": 4, "total_chunks": 4},
                   audio={"format": "mp3", "content_type": "audio/mpeg", "size_bytes": len(AUDIO),
                          "duration_seconds": 7.4})
    podcast["cost"].update(usage_based_usd=0.214 if podcast["provider"] == "google" else 0.297,
                           charged_to_budget_usd=0.214)
    length = podcast.get("length")
    if length and length["status"] == "pending":
        thin = length["source_words"] < length["target_words"]
        ratio = 0.58 if thin else 0.97
        script_words = int(length["target_words"] * (0.6 if thin else 0.98))
        actual = round(length["target_seconds"] * ratio, 1)
        reasons = ["thin_sources", "script_short"] if thin else []
        length.update(actual_seconds=actual, ratio=ratio, status="short" if thin else "ok",
                      script_words=script_words, measured_words_per_minute=round(script_words / (actual / 60)),
                      expansion="done" if thin else "not_needed", reasons=reasons,
                      message=length_message(reasons, podcast["duration_minutes"], podcast["language"] == "fr")
                      if thin else None)


def podcast_out(podcast):
    stage_of(podcast)
    return {k: v for k, v in podcast.items() if k not in ("started", "fail_once", "user")}


class Handler(projects_mock.Handler):
    def _send_audio(self, podcast):
        data, status, headers = AUDIO, 200, {}
        header = self.headers.get("Range")
        if header and header.startswith("bytes="):
            start, _, end = header[6:].partition("-")
            start = int(start or 0)
            end = min(int(end) if end else len(AUDIO) - 1, len(AUDIO) - 1)
            data, status = AUDIO[start:end + 1], 206
            headers["Content-Range"] = f"bytes {start}-{end}/{len(AUDIO)}"
        self.send_response(status)
        self.send_header("Content-Type", "audio/mpeg")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "private, no-store")
        for k, v in headers.items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def _route(self, method):
        path = self.path.split("?")[0]
        parts = path.strip("/").split("/")
        if parts[:2] not in (["api", "podcasts"], ["api", "podcast-prompt"], ["api", "podcast-audio"],
                             ["api", "podcast-tts-settings"], ["api", "podcast-voices"]):
            return super()._route(method)

        if parts[:2] == ["api", "podcast-audio"]:
            # Signed link: the mock only checks that a signature is present.
            podcast = next((p for ps in PODCASTS.values() for p in ps if str(p["id"]) == parts[2]), None)
            if podcast is None or "sig=" not in self.path:
                return self._send(403, {"detail": "This link has expired.", "code": "link_expired"})
            return self._send_audio(podcast)

        user = self._user()
        if user is None:
            return self._send(401, {"detail": "Not authenticated"})
        lang = user["language"]
        fr = lang == "fr"

        if parts[:2] == ["api", "podcast-prompt"]:
            if not user["is_admin"]:
                return self._send(403, {"detail": "Admins only"})
            if method == "PUT":
                text = (self._body().get("instruction") or "").strip()
                if not 1 <= len(text) <= 8000:
                    return self._send(422, {"detail": [{"msg": "Instruction must be 1 to 8000 characters"}]})
                PODCAST_PROMPT.update(instruction=text, updated_at=ts())
            elif method == "DELETE":
                PODCAST_PROMPT.update(instruction=DEFAULT_PROMPT, updated_at=ts())
            return self._send(200, dict(PODCAST_PROMPT, default_instruction=DEFAULT_PROMPT,
                                        is_default=PODCAST_PROMPT["instruction"] == DEFAULT_PROMPT))

        if parts[:2] in (["api", "podcast-tts-settings"], ["api", "podcast-voices"]):
            if not user["is_admin"]:
                return self._send(403, {"detail": "Admins only"})
            query = {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}
            if parts[1] == "podcast-voices":
                provider = query.get("provider")
                if provider not in PROVIDER_VOICES:
                    return self._send(422, {"detail": [{"msg": "Unknown provider"}]})
                q = (query.get("q") or "").lower()
                voices = [v for v in PROVIDER_VOICES[provider]
                          if (not query.get("language") or query["language"] in v["languages"])
                          and (not q or q in (v["name"] + " " + (v["description"] or "")).lower())
                          and (query.get("official") != "true" or v["official"])]
                note = ("Choisissez une voix enregistrée dans la langue du podcast : l’accent vient de la voix."
                        if fr else "Pick a voice recorded in the podcast's language: the accent comes from the voice.")
                return self._send(200, {"voices": voices, "note": note if provider == "fish" else None})
            if method == "PUT":
                body = self._body()
                for provider, languages in body.items():
                    for language, conf in (languages or {}).items():
                        if provider not in TTS_DEFAULTS or language not in TTS_DEFAULTS[provider]:
                            return self._send(422, {"detail": [{"msg": "Unknown provider or language"}]})
                        known = {v["id"] for v in PROVIDER_VOICES[provider]}
                        for role in (conf.get("roles") or {}).values():
                            if role.get("voice_id") not in known:
                                return self._send(422, {"detail": f"{role.get('voice_id')} isn't a {provider} voice.",
                                                        "code": "invalid_voice", "voice_id": role.get("voice_id")})
                for provider, languages in body.items():
                    for language, conf in languages.items():
                        current = TTS_SETTINGS["settings"][provider][language]
                        for name, role in (conf.get("roles") or {}).items():
                            current["roles"][name] = {k: role.get(k, "") for k in ("voice_id", "label", "style")}
                        if provider == "fish" and conf.get("speed") is not None:
                            current["speed"] = float(conf["speed"])
                TTS_SETTINGS["updated_at"] = ts()
            elif method == "DELETE":
                provider, language = query.get("provider"), query.get("language")
                if provider and language:
                    TTS_SETTINGS["settings"][provider][language] = copy.deepcopy(TTS_DEFAULTS[provider][language])
                else:
                    TTS_SETTINGS["settings"] = copy.deepcopy(TTS_DEFAULTS)
                TTS_SETTINGS["updated_at"] = ts()
            return self._send(200, tts_out())

        podcasts = PODCASTS.setdefault(user["id"], [])
        library = LIBRARIES[user["id"]]
        projects = projects_mock.PROJECTS[user["id"]]

        def check_request(body):
            """Returns (project, links, None) or (None, None, (status, error body))."""
            project = next((p for p in projects if str(p["id"]) == str(body.get("project_id"))), None)
            if project is None:
                return None, None, (404, {"detail": "Project not found", "code": "not_found"})
            link_ids = body.get("link_ids") or []
            if not 1 <= len(link_ids) <= 20 or body.get("provider") not in ("google", "fish") \
                    or body.get("style") not in ("narrator", "two_hosts") \
                    or body.get("duration_minutes") not in (5, 10, 15, 20):
                return None, None, (422, {"detail": [{"msg": "Invalid podcast request"}]})
            links = [next((l for l in library if l["id"] == i), None) for i in link_ids]
            if any(l is None for l in links):
                return None, None, (404, {"detail": "Link not found", "code": "not_found"})
            if any(project["id"] not in l["project_ids"] for l in links):
                return None, None, (422, {"detail": "Some videos aren't in this project.", "code": "not_in_project"})
            return project, links, None

        if parts == ["api", "podcasts", "options"]:
            return self._send(200, {
                "providers": [
                    {"id": "google", "available": True, "model": "gemini-3.8-flash-tts",
                     "styles": ["narrator", "two_hosts"], "languages": ["en", "fr"], "reason": None},
                    {"id": "fish", "available": True, "model": "s3-pro",
                     "styles": ["narrator", "two_hosts"], "languages": ["en", "fr"], "reason": None}],
                "durations": [5, 10, 15, 20], "styles": ["narrator", "two_hosts"], "storage_configured": True,
                "can_generate": True, "budget": budget_out(user)})

        if parts == ["api", "podcasts", "estimate"] and method == "POST":
            body = self._body()
            project, links, problem = check_request(body)
            if problem:
                return self._send(*problem)
            missing = [l["id"] for l in links if not usable(l)]
            body.setdefault("language", lang)
            body["_project_name"] = project["name"]
            wpm, target_words, source_words = length_plan(body, links)
            thin = source_words < target_words
            length = {"target_words": target_words, "words_per_minute": wpm, "source_words": source_words,
                      "warning": "thin_sources" if thin else None,
                      "message": (("Les vidéos cochées sont plus courtes que le script demandé : l’épisode sera "
                                   "probablement plus court." if fr else "The ticked videos are shorter than the "
                                   "requested script: the episode will probably be shorter.") if thin else None)}
            cost = {"currency": "USD", "price_known": True, "estimated_max_usd": estimated_max(body),
                    "script_usd": 0.004, "audio_usd": estimated_max(body) - 0.004}
            out = {"can_generate": True, "code": None, "message": None, "cost": cost,
                   "sources": [{"link_id": l["id"], "title": l["title"], "has_analysis": bool(l.get("analysis")),
                                "has_transcript": bool(l.get("analysis")),
                                "has_text": usable(l), "usable": usable(l), "type": source_kind(l)}
                               for l in links],
                   "missing_link_ids": missing, "budget": budget_out(user), "length": length}
            if missing:
                out.update(can_generate=False, code="missing_sources",
                           message="Certaines vidéos n’ont ni analyse ni transcription." if fr
                           else "Some videos have neither an analysis nor a transcript.")
            elif "budget" in project["name"].lower():
                out.update(can_generate=False, code="budget_exhausted",
                           message="Le budget mensuel commun est épuisé. Réessayez le mois prochain." if fr
                           else "The shared monthly budget is used up. Try again next month.")
            return self._send(200, out)

        if parts == ["api", "podcasts"] and method == "GET":
            return self._send(200, [podcast_out(p) for p in sorted(podcasts, key=lambda p: -p["id"])])

        if parts == ["api", "podcasts"] and method == "POST":
            body = self._body()
            project, links, problem = check_request(body)
            if problem:
                return self._send(*problem)
            missing = [l["id"] for l in links if not usable(l)]
            if missing:
                return self._send(422, {"detail": "Some videos have neither an analysis nor a transcript.",
                                        "code": "missing_sources", "missing_link_ids": missing})
            if "budget" in project["name"].lower():
                return self._send(402, {"detail": "The shared monthly budget is used up.", "code": "budget_exhausted",
                                        "budget": budget_out(user), "estimated_max_usd": estimated_max(body)})
            active = next((p for p in podcasts if podcast_out(p)["status"] in ("queued", "running")), None)
            if active:
                return self._send(409, {"detail": "Vous avez déjà un podcast en cours." if fr
                                        else "You already have a podcast in progress.",
                                        "code": "podcast_in_progress", "podcast_id": active["id"]})
            NEXT_PODCAST_ID[0] += 1
            language = body.get("language") or lang
            body["language"] = language
            body["_project_name"] = project["name"]
            wpm, target_words, source_words = length_plan(body, links)
            title = f"Podcast – {project['name']}"
            podcast = {
                "id": NEXT_PODCAST_ID[0], "title": title, "project_id": project["id"], "project_name": project["name"],
                "provider": body["provider"], "model": "gemini-3.8-flash-tts" if body["provider"] == "google" else "s3-pro",
                "style": body["style"], "duration_minutes": body["duration_minutes"], "language": language,
                "status": "queued", "stage": "queued", "progress": {"percent": 0, "completed_chunks": 0, "total_chunks": 4},
                "queue_position": None, "error": None, "created_at": ts(), "updated_at": ts(), "completed_at": None,
                "audio": None,
                "cost": {"currency": "USD", "price_known": True, "estimated_max_usd": estimated_max(body),
                         "usage_based_usd": None, "provider_reported_usd": None, "charged_to_budget_usd": 0.0,
                         "uncertain": False},
                "sources": [{"link_id": l["id"], "title": l["title"], "url": l["url"], "type": source_kind(l),
                             "used": ["analysis" if l.get("analysis") else "document_text"],
                             "truncated": False} for l in links],
                "missing_sources": [],
                "length": {"target_seconds": body["duration_minutes"] * 60, "actual_seconds": None, "ratio": None,
                           "status": "pending", "target_words": target_words, "script_words": None,
                           "words_per_minute": wpm, "measured_words_per_minute": None, "source_words": source_words,
                           "expansion": None, "reasons": [], "message": None},
                "voices": voices_snapshot(body["provider"], language, body["style"]),
                "started": time.time(), "fail_once": "fail" in project["name"].lower(),
            }
            podcasts.append(podcast)
            return self._send(202, podcast_out(podcast))

        podcast = next((p for p in podcasts if str(p["id"]) == parts[2]), None) if len(parts) > 2 else None
        if podcast is None:
            return self._send(404, {"detail": "Podcast not found", "code": "not_found"})
        rest = parts[3:]
        current = podcast_out(podcast)
        if rest == [] and method == "GET":
            return self._send(200, current)
        if rest == [] and method == "DELETE":
            if current["status"] == "running":
                return self._send(409, {"detail": "This podcast is being made: wait until it's finished.",
                                        "code": "podcast_busy"})
            podcasts.remove(podcast)
            return self._send(204)
        if rest == ["audio"] and method == "GET":
            if current["status"] != "done":
                return self._send(409, {"detail": "The audio isn't ready yet.", "code": "audio_not_ready"})
            return self._send_audio(podcast)
        if rest == ["audio-url"] and method == "POST":
            if current["status"] != "done":
                return self._send(409, {"detail": "The audio isn't ready yet.", "code": "audio_not_ready"})
            return self._send(200, {"url": f"/api/podcast-audio/{podcast['id']}?exp=9999999999&sig=mock",
                                    "expires_at": ts()})
        if rest == ["retry"] and method == "POST":
            error = current.get("error")
            if current["status"] != "error" or not (error or {}).get("retryable"):
                return self._send(409, {"detail": "This podcast can't be retried.", "code": "not_retryable"})
            if error.get("may_recharge") and not self._body().get("accept_possible_recharge"):
                return self._send(409, {"detail": "Retrying may be billed again: please confirm.",
                                        "code": "confirmation_required"})
            # Resume at the audio step: the saved script is reused.
            podcast.update(status="running", stage="audio", error=None, updated_at=ts(),
                           started=time.time() - STAGES[0][1] - STAGES[1][1])
            return self._send(202, podcast_out(podcast))
        if rest == ["script"] and method == "GET":
            if current["status"] in ("queued",) or current["stage"] == "script":
                return self._send(409, {"detail": "The script isn't ready yet.", "code": "script_not_ready"})
            return self._send(200, {"title": podcast["title"], "language": podcast["language"],
                                    "style": podcast["style"], "speakers": ["Host"],
                                    "segments": [{"speaker": "Host", "text": "Welcome to your podcast."}],
                                    "word_count": 4})
        self._send(404, {"detail": "Not found"})


if __name__ == "__main__":
    import sys
    from mock_server_v2 import ThreadingHTTPServer
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
