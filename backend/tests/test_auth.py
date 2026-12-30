import base64
import hashlib
from datetime import timedelta
from urllib.parse import parse_qs, urlparse

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from sqlalchemy import update

from app.database import SessionLocal
from app.models import MobileAuthCode, User, utcnow

from .conftest import ADMIN_EMAIL, ANON, login, neon_jwt
from .test_api import ISO_Z

YT = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"


def bearer(token):
    return {"Authorization": f"Bearer {token}"}


# ---------- Web sign-in ----------


def test_session_exchange_and_me(client):
    r = client.post("/api/auth/session", headers={**bearer(neon_jwt("Bob@Example.com")), "Accept-Language": "fr-FR,fr;q=0.9"})
    assert r.status_code == 200
    body = r.json()
    assert body["token"].startswith("lk_") and body["token_type"] == "Bearer" and ISO_Z.match(body["expires_at"])
    assert body["user"] == {"id": body["user"]["id"], "email": "bob@example.com", "name": "Bob", "image": None,
                            "language": "fr", "preferred_languages": ["fr", "en"], "platforms": [],
                            "onboarding_completed_at": None, "role": "user", "is_admin": False, "is_owner": False,
                            "can_see_costs": False, "auto_analyze_on_capture": True,
                            "daily_limit": 20, "analyses_today": 0}
    headers = bearer(body["token"])
    assert client.get("/api/me", headers=headers).json() == body["user"]

    r = client.patch("/api/me", json={"language": "en"}, headers=headers)
    assert r.status_code == 200 and r.json()["language"] == "en"
    assert client.patch("/api/me", json={"language": "de"}, headers=headers).status_code == 200
    assert client.patch("/api/me", json={"language": "invalid-language-code"}, headers=headers).status_code == 422
    assert client.patch("/api/me", json={"language": "en"}, headers=headers).status_code == 200
    # Signing in again keeps the chosen language.
    again = client.post("/api/auth/session", headers={**bearer(neon_jwt("Bob@Example.com")), "Accept-Language": "fr"})
    assert again.json()["user"]["language"] == "en"

    me = client.get("/api/me").json()  # the fixture's admin
    assert me["is_admin"] is True and me["daily_limit"] is None and me["language"] == "en"


def test_invalid_neon_jwts_are_rejected(client, monkeypatch):
    for token in [neon_jwt("a@b.c", expires_in=-120), neon_jwt("a@b.c", key=Ed25519PrivateKey.generate()),
                  neon_jwt("a@b.c", aud="https://evil.test"), neon_jwt("a@b.c", iss="https://evil.test"),
                  neon_jwt("", sub="x"), "garbage"]:
        assert client.post("/api/auth/session", headers=bearer(token)).status_code == 401
    assert client.post("/api/auth/session", headers=ANON).status_code == 401
    # An app token can't be used to create another one.
    token = client.headers["Authorization"].split()[1]
    assert client.post("/api/auth/session", headers=bearer(token)).status_code == 401
    monkeypatch.delenv("NEON_AUTH_URL")
    assert client.post("/api/auth/session", headers=bearer(neon_jwt("a@b.c"))).status_code == 401


def test_logout_revokes_the_token(client):
    headers = login(client, "bob@example.com")
    assert client.post("/api/auth/logout", headers=headers).status_code == 204
    assert client.get("/api/me", headers=headers).status_code == 401
    assert client.get("/api/me").status_code == 200  # other sessions are not affected


def test_public_config(client):
    assert client.get("/api/config", headers=ANON).json() == {"neon_auth_url": "https://auth.test/neondb/auth",
                                                         "mobile_redirect_uris": [EXTENSION, "linksapp://auth"]}


EXTENSION = "https://hfpfdchkdmadlckjlgebfddoongpblpp.chromiumapp.org/"


def test_chrome_extension_can_sign_in_and_its_address_is_configurable(client, monkeypatch):
    verifier, challenge = pkce()
    r = authorize(client, challenge, redirect_uri=EXTENSION)
    assert r.status_code == 200 and r.json()["redirect_url"].startswith(EXTENSION + "?code=")
    monkeypatch.setenv("EXTENSION_REDIRECT_URIS", "https://other.chromiumapp.org/")
    assert authorize(client, challenge, redirect_uri=EXTENSION).status_code == 400
    assert authorize(client, challenge, redirect_uri="https://other.chromiumapp.org/").status_code == 200
    assert authorize(client, challenge, redirect_uri="https://evil.example/").status_code == 400


# ---------- iPhone sign-in (one-time code + PKCE) ----------


def pkce():
    verifier = "v" * 20 + base64.urlsafe_b64encode(b"some random bytes here!!").decode().rstrip("=")
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    return verifier, challenge


def authorize(client, challenge, redirect_uri="linksapp://auth", email="bob@example.com", headers=None):
    return client.post(
        "/api/auth/mobile/authorize",
        json={"redirect_uri": redirect_uri, "state": "st 1", "code_challenge": challenge, "code_challenge_method": "S256"},
        headers=headers or bearer(neon_jwt(email)),
    )


def test_mobile_flow(client):
    verifier, challenge = pkce()
    r = authorize(client, challenge)
    assert r.status_code == 200
    url = urlparse(r.json()["redirect_url"])
    assert f"{url.scheme}://{url.netloc}" == "linksapp://auth"
    query = parse_qs(url.query)
    assert query["state"] == ["st 1"]
    code = query["code"][0]

    assert client.post("/api/auth/mobile/token", json={"code": code, "code_verifier": "x" * 43},
                       headers=ANON).status_code == 400
    r = client.post("/api/auth/mobile/token", json={"code": code, "code_verifier": verifier}, headers=ANON)
    assert r.status_code == 200
    assert r.json()["user"]["email"] == "bob@example.com"  # bound to the Neon-verified user
    assert client.get("/api/me", headers=bearer(r.json()["token"])).json()["email"] == "bob@example.com"
    # Single use.
    r = client.post("/api/auth/mobile/token", json={"code": code, "code_verifier": verifier}, headers=ANON)
    assert r.status_code == 400 and r.json()["detail"] == "Invalid or expired code"


def test_mobile_authorize_checks(client):
    verifier, challenge = pkce()
    for uri in ["linksapp://auth/", "linksapp://auth?x=1", "LINKSAPP://auth", "https://evil.test/auth", "linksapp://other"]:
        assert authorize(client, challenge, redirect_uri=uri).status_code == 400, uri
    assert authorize(client, challenge, headers=ANON).status_code == 401
    assert authorize(client, challenge, headers={"Authorization": client.headers["Authorization"]}).status_code == 401
    assert authorize(client, "too-short").status_code == 422
    assert client.post("/api/auth/mobile/token", json={"code": "nope", "code_verifier": verifier},
                       headers=ANON).status_code == 400


def test_mobile_code_expires(client):
    verifier, challenge = pkce()
    code = parse_qs(urlparse(authorize(client, challenge).json()["redirect_url"]).query)["code"][0]
    with SessionLocal() as db:
        db.execute(update(MobileAuthCode).values(expires_at=utcnow() - timedelta(seconds=1)))
        db.commit()
    assert client.post("/api/auth/mobile/token", json={"code": code, "code_verifier": verifier},
                       headers=ANON).status_code == 400


# ---------- Libraries, shared analyses, admin rules ----------


def test_each_user_has_their_own_library_with_shared_analyses(client, fake_ai):
    admin_link = client.post("/api/links", json={"url": YT}).json()
    assert admin_link["analysis_status"] == "done" and len(fake_ai.requests) == 1

    bob = login(client, "bob@example.com")
    assert client.get("/api/links", headers=bob).json() == []
    assert client.get(f"/api/links/{admin_link['id']}", headers=bob).status_code == 404
    assert client.delete(f"/api/links/{admin_link['id']}", headers=bob).status_code == 404

    r = client.post("/api/links", json={"url": "https://youtu.be/dQw4w9WgXcQ"}, headers=bob)
    assert r.status_code == 201  # new in Bob's library...
    assert r.json()["id"] != admin_link["id"]
    assert r.json()["analysis"] == admin_link["analysis"]  # ...with the shared analysis
    assert len(fake_ai.requests) == 1 and fake_ai.transcript_calls == 1  # no new TranscriptAPI / Gemini call
    assert client.get("/api/me", headers=bob).json()["analyses_today"] == 0  # cache hits are free

    # Removing it from Bob's library doesn't touch the admin's.
    assert client.delete(f"/api/links/{r.json()['id']}", headers=bob).status_code == 204
    assert client.get(f"/api/links/{admin_link['id']}").json()["analysis_status"] == "done"


def test_analysis_language_follows_the_profile(client, fake_ai):
    client.post("/api/links", json={"url": YT})
    assert "Output language: English" in fake_ai.requests[0]

    marie = login(client, "marie@example.com", accept_language="fr-FR")
    r = client.post("/api/links", json={"url": YT}, headers=marie).json()
    assert r["language"] == "fr" and r["analysis"]["language"] == "fr"
    assert len(fake_ai.requests) == 2 and "Output language: French" in fake_ai.requests[1]
    assert fake_ai.transcript_calls == 1  # transcript reused

    # Marie switches to English and shares it again: the English analysis is reused.
    client.patch("/api/me", json={"language": "en"}, headers=marie)
    again = client.post("/api/links", json={"url": "https://youtu.be/dQw4w9WgXcQ"}, headers=marie)
    assert again.status_code == 200 and again.json()["id"] == r["id"] and again.json()["language"] == "en"
    assert len(fake_ai.requests) == 2


def test_only_admins_edit_prompts_and_force_reanalysis(client, fake_ai):
    bob = login(client, "bob@example.com")
    assert client.get("/api/prompts", headers=bob).status_code == 403
    assert client.post("/api/prompts", json={"title": "x", "instruction": "y"}, headers=bob).status_code == 403

    link = client.post("/api/links", json={"url": YT}, headers=bob).json()
    r = client.post(f"/api/links/{link['id']}/analyze", headers=bob)
    assert r.status_code == 403  # already done: only an admin can regenerate shared content

    # Retry is allowed after an error.
    fake_ai.transcript_error = Exception("boom")
    failed = client.post("/api/links", json={"url": "https://youtu.be/9hE5-98ZeCg"}, headers=bob).json()
    assert failed["analysis_status"] == "error"
    fake_ai.transcript_error = None
    r = client.post(f"/api/links/{failed['id']}/analyze", headers=bob)
    assert r.status_code == 200 and r.json()["analysis_status"] == "done"

    # An admin email that Google hasn't verified is not an admin.
    fake = login(client, ADMIN_EMAIL + ".evil.test")
    assert client.get("/api/me", headers=fake).json()["is_admin"] is False
    # An unverified email can't sign in at all (no one can pose as the admin or the legacy owner).
    unverified = client.post("/api/auth/session", headers=bearer(neon_jwt(ADMIN_EMAIL, verified=False, sub="other")))
    assert unverified.status_code == 401 and "verify" in unverified.json()["detail"]


def test_daily_limit_on_new_analyses(client, fake_ai, monkeypatch):
    monkeypatch.setenv("DAILY_ANALYSIS_LIMIT", "1")
    client.post("/api/links", json={"url": YT})  # admin: cached for everyone afterwards
    bob = login(client, "bob@example.com")
    assert client.post("/api/links", json={"url": "https://youtu.be/9hE5-98ZeCg"}, headers=bob).json()["analysis_status"] == "done"

    r = client.post("/api/links", json={"url": "https://youtu.be/aaaaaaaaaaa"}, headers=bob)
    assert r.status_code == 201  # the link is still saved
    assert r.json()["analysis_status"] == "error"
    assert r.json()["analysis_error"] == "Daily limit of 1 new analyses reached. Try again tomorrow."
    assert len(fake_ai.requests) == 2
    # Cached videos are still free, and the limit message isn't shown to other users.
    assert client.post("/api/links", json={"url": YT}, headers=bob).json()["analysis_status"] == "done"
    assert client.get("/api/me", headers=bob).json()["analyses_today"] == 1
    # Admins have no limit.
    for i in range(3):
        assert client.post("/api/links", json={"url": f"https://youtu.be/bbbbbbbbbb{i}"}).json()["analysis_status"] == "done"


# ---------- Old shared X-API-Key (transition) ----------


def test_legacy_api_key_acts_as_owner(client, monkeypatch):
    from fastapi.testclient import TestClient

    from app.database import Base, engine
    from app.main import app

    Base.metadata.drop_all(bind=engine)
    with TestClient(app) as c:
        legacy = {"X-API-Key": "test-key"}
        r = c.get("/api/links", headers=legacy)
        assert r.status_code == 401 and "Please sign in" in r.json()["detail"]
        # An old, unverified row with the owner's email is ignored.
        with SessionLocal() as db:
            db.add(User(id="impostor", email=ADMIN_EMAIL, email_verified=False, language="en"))
            db.commit()
        assert c.get("/api/links", headers=legacy).status_code == 401
        owner = login(c)
        # Legacy X-API-Key fallback is disabled for public release security, even when the owner exists.
        assert c.post("/api/links", json={"url": "https://a.com"}, headers=legacy).status_code == 401
        link = c.post("/api/links", json={"url": "https://a.com"}, headers=owner)
        assert link.status_code == 201
        assert [l["id"] for l in c.get("/api/links", headers=owner).json()] == [link.json()["id"]]
        monkeypatch.delenv("API_KEY")
        assert c.get("/api/links", headers=legacy).status_code == 401
