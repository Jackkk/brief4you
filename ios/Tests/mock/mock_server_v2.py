"""Local mock of the links backend v2 (Google sign-in contract) for testing the iOS app + share extension.

Sign-in:  GET /mobile-login?redirect_uri&state&code_challenge&code_challenge_method=S256
          -> 302 linksapp://auth?code=…&state=…   (PKCE checked at token exchange)
          GET /mock/login-as?user=admin|normal|error   chooses who the next login is ("error" -> error redirect)
Auth:     Authorization: Bearer lk_… (or X-API-Key = admin), else 401.

POST /api/links by URL:
  - "slow"  -> waits 10 s then done      - "fail"  -> analysis error (analyze then succeeds)
  - "limit" -> daily limit error         - "flaky" -> first call 503
  - non-YouTube -> status "none"         - same URL again -> 200 (already in library)
"""
import base64
import hashlib
import json
import secrets
import sys
import time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

LOGIN_AS = ["admin"]
CODES = {}       # code -> (challenge, user_id)
TOKENS = {}      # token -> user_id
FLAKY_SEEN = set()
NEXT_ID = [100]

USERS = {
    "admin": {"id": "u_admin", "email": "jack@example.com", "name": "Jack Roubaud", "image": None,
              "language": "en", "is_admin": True, "daily_limit": None, "analyses_today": 7},
    "normal": {"id": "u_normal", "email": "marie@example.com", "name": "Marie Dupont", "image": None,
               "language": "fr", "is_admin": False, "daily_limit": 20, "analyses_today": 3},
}

SECTIONS = {
    "en": [
        {"prompt_id": 1, "title": "Summary", "content":
            "The talk explains how **large language models** turn a prompt into an answer, one token at a time.\n\n"
            "The speaker compares training to *reading the whole internet* and then practising on curated examples."},
        {"prompt_id": 2, "title": "Main insights", "content":
            "- Models predict the **next token**, not whole sentences.\n"
            "- Fine-tuning shapes *how* a model answers more than *what* it knows.\n"
            "- Good prompts give context, an example and the expected format."},
        {"prompt_id": 3, "title": "Conclusion", "content":
            "1. Treat the model as a fast but literal assistant.\n"
            "2. Check facts that matter.\n"
            "3. Iterate on the prompt instead of starting over."},
    ],
    "fr": [
        {"prompt_id": 1, "title": "Résumé", "content":
            "La conférence explique comment les **grands modèles de langage** transforment un prompt en réponse, "
            "un token à la fois.\n\nL’intervenant compare l’entraînement à *la lecture de tout Internet*, "
            "suivie d’exercices sur des exemples choisis."},
        {"prompt_id": 2, "title": "Idées principales", "content":
            "- Les modèles prédisent le **token suivant**, pas des phrases entières.\n"
            "- L’ajustement fin façonne *la manière* de répondre plus que *le savoir*.\n"
            "- Un bon prompt donne du contexte, un exemple et le format attendu."},
        {"prompt_id": 3, "title": "Conclusion", "content":
            "1. Voyez le modèle comme un assistant rapide mais littéral.\n"
            "2. Vérifiez les faits importants.\n"
            "3. Améliorez le prompt au lieu de tout recommencer."},
    ],
}

PROMPTS = [
    {"id": 1, "title": "Summary", "instruction": "Summarise the video in one or two short paragraphs.", "position": 1, "enabled": True},
    {"id": 2, "title": "Main insights", "instruction": "List the main insights as 3 to 6 bullet points.", "position": 2, "enabled": True},
    {"id": 3, "title": "Conclusion", "instruction": "Give the speaker's conclusion and what to do next.", "position": 3, "enabled": True},
    {"id": 4, "title": "Key quotes", "instruction": "List the 3 most memorable quotes of the video.", "position": 4, "enabled": False},
]


def ts(minutes_ago=0):
    return (datetime.now(timezone.utc) - timedelta(minutes=minutes_ago)).strftime("%Y-%m-%dT%H:%M:%SZ")


def is_youtube(url):
    return "youtube.com" in url or "youtu.be" in url


def analysis(lang, minutes_ago=0):
    return {"model": "gemini-3.5-flash-lite", "generated_at": ts(minutes_ago), "language": lang,
            "sections": SECTIONS[lang]}


def make_link(url, title, lang, status, minutes_ago=0, error=None):
    NEXT_ID[0] += 1
    return {"id": NEXT_ID[0], "url": url, "title": title, "created_at": ts(minutes_ago), "updated_at": ts(minutes_ago),
            "video_id": url.rsplit("=", 1)[-1] if is_youtube(url) else None, "language": lang,
            "analysis_status": status, "analysis_error": error,
            "analysis": analysis(lang, minutes_ago) if status == "done" else None}


def seed(lang):
    return [
        make_link("https://www.youtube.com/watch?v=zjkBMFhNj_g", "Intro to Large Language Models", lang, "done", 12),
        make_link("https://www.youtube.com/watch?v=aircAruvnKk", "But what is a neural network?", lang, "error", 95,
                  "No transcript available for this video (captions are disabled)."),
        make_link("https://www.youtube.com/watch?v=wjZofJX0v4M", "Transformers, explained visually", lang, "none", 300),
        make_link("https://developer.apple.com/documentation/swiftui", "SwiftUI documentation", lang, "none", 2000),
    ]


LIBRARIES = {uid: seed(u["language"]) for uid, u in ((u["id"], u) for u in USERS.values())}


def user_by_id(uid):
    return next(u for u in USERS.values() if u["id"] == uid)


class Handler(BaseHTTPRequestHandler):
    def _send(self, status, body=None, headers=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        if body is not None:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _body(self):
        length = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(length) or b"{}") if length else {}

    def _user(self):
        auth = self.headers.get("Authorization", "")
        if auth.startswith("Bearer ") and auth[7:] in TOKENS:
            return user_by_id(TOKENS[auth[7:]])
        if self.headers.get("X-API-Key"):
            return USERS["admin"]
        return None

    def _route(self, method):
        parsed = urlparse(self.path)
        parts = parsed.path.strip("/").split("/")
        query = {k: v[0] for k, v in parse_qs(parsed.query).items()}

        if method == "GET" and parts == ["health"]:
            return self._send(200, {"status": "ok"})
        if method == "GET" and parts == ["api", "version"]:
            return self._send(200, {"version": "1.0.0", "commit": "abc1234" + "0" * 33, "commit_short": "abc1234",
                                    "commit_source": "render", "branch": "main", "dirty": None,
                                    "repository": "Jackkk/links-app", "commit_url": None})
        if method == "GET" and parts == ["mock", "login-as"]:
            LOGIN_AS[0] = query.get("user", "admin")
            return self._send(200, {"next_login": LOGIN_AS[0]})
        if method == "GET" and parts == ["mobile-login"]:
            state = query.get("state", "")
            if LOGIN_AS[0] == "error":
                q = urlencode({"error": "access_denied", "error_description": "Google sign-in was cancelled", "state": state})
            else:
                code = secrets.token_urlsafe(16)
                CODES[code] = (query.get("code_challenge"), USERS[LOGIN_AS[0]]["id"])
                q = urlencode({"code": code, "state": state})
            return self._send(302, None, {"Location": f"{query.get('redirect_uri', 'linksapp://auth')}?{q}"})
        if method == "POST" and parts == ["api", "auth", "mobile", "token"]:
            body = self._body()
            entry = CODES.pop(body.get("code"), None)
            verifier = body.get("code_verifier", "")
            challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
            if entry is None or entry[0] != challenge:
                return self._send(400, {"detail": "Invalid or expired code"})
            token = "lk_" + secrets.token_urlsafe(24)
            TOKENS[token] = entry[1]
            return self._send(200, {"token": token, "token_type": "Bearer", "expires_at": ts(-525600),
                                    "user": user_by_id(entry[1])})

        if not parts or parts[0] != "api":
            return self._send(404, {"detail": "Not found"})
        user = self._user()
        if user is None:
            return self._send(401, {"detail": "Not authenticated"})
        library = LIBRARIES[user["id"]]

        if parts == ["api", "me"]:
            if method == "PATCH":
                lang = self._body().get("language")
                if lang not in ("en", "fr"):
                    return self._send(422, {"detail": [{"msg": "language must be en or fr"}]})
                user["language"] = lang
            return self._send(200, user)
        if method == "POST" and parts == ["api", "auth", "logout"]:
            TOKENS.pop(self.headers.get("Authorization", "")[7:], None)
            return self._send(204)

        if parts == ["api", "links"]:
            if method == "GET":
                return self._send(200, library)
            body = self._body()
            url = body.get("url", "")
            if not url.startswith("http"):
                return self._send(422, {"detail": [{"msg": "Input should be a valid URL"}]})
            if "flaky" in url and url not in FLAKY_SEEN:
                FLAKY_SEEN.add(url)
                return self._send(503, {"detail": "Service unavailable"})
            existing = next((l for l in library if l["url"] == url), None)
            if existing:
                return self._send(200, existing)
            lang = user["language"]
            title = body.get("title") or ("How Large Language Models Work" if is_youtube(url) else None)
            if not is_youtube(url):
                link = make_link(url, title, lang, "none")
            elif "limit" in url:
                link = make_link(url, title, lang, "error",
                                 error="Daily limit of 20 new analyses reached. Try again tomorrow.")
            elif "fail" in url:
                time.sleep(2)
                link = make_link(url, title, lang, "error",
                                 error="No transcript available for this video (captions are disabled).")
            else:
                time.sleep(10 if "slow" in url else 2)
                link = make_link(url, title, lang, "done")
                user["analyses_today"] += 1
            library.insert(0, link)
            return self._send(201, link)

        if len(parts) >= 3 and parts[:2] == ["api", "links"]:
            link = next((l for l in library if str(l["id"]) == parts[2]), None)
            if link is None:
                return self._send(404, {"detail": "Link not found"})
            if len(parts) == 3 and method == "GET":
                return self._send(200, link)
            if len(parts) == 3 and method == "DELETE":
                library.remove(link)
                return self._send(204)
            if parts[3:] == ["analyze"] and method == "POST":
                if not user["is_admin"] and link["analysis_status"] == "done":
                    return self._send(403, {"detail": "This video already has an analysis."})
                time.sleep(3)
                if not is_youtube(link["url"]):
                    link.update(analysis_status="error", analysis_error="Only YouTube videos can be analysed.")
                    return self._send(200, link)
                link.update(analysis_status="done", analysis_error=None, analysis=analysis(user["language"]),
                            language=user["language"], updated_at=ts())
                return self._send(200, link)

        if parts[:2] == ["api", "prompts"]:
            if not user["is_admin"]:
                return self._send(403, {"detail": "Admins only"})
            if len(parts) == 2 and method == "GET":
                return self._send(200, sorted(PROMPTS, key=lambda p: p["position"]))
            if len(parts) == 2 and method == "POST":
                body = self._body()
                prompt = {"id": max(p["id"] for p in PROMPTS) + 1, "title": body["title"],
                          "instruction": body["instruction"], "enabled": body.get("enabled", True),
                          "position": max(p["position"] for p in PROMPTS) + 1}
                PROMPTS.append(prompt)
                return self._send(201, prompt)
            prompt = next((p for p in PROMPTS if str(p["id"]) == parts[2]), None) if len(parts) == 3 else None
            if prompt is None:
                return self._send(404, {"detail": "Prompt not found"})
            if method == "PUT":
                prompt.update({k: v for k, v in self._body().items() if k in prompt and k != "id"})
                return self._send(200, prompt)
            if method == "DELETE":
                PROMPTS.remove(prompt)
                return self._send(204)

        self._send(404, {"detail": "Not found"})

    def do_GET(self): self._route("GET")
    def do_POST(self): self._route("POST")
    def do_PUT(self): self._route("PUT")
    def do_PATCH(self): self._route("PATCH")
    def do_DELETE(self): self._route("DELETE")

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s %s\n" % (self.command, self.path.split("?")[0], args[1] if len(args) > 1 else ""))


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
