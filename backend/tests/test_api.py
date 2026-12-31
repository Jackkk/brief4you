import re
import time

from .conftest import ANON, AUTH

ISO_Z = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")


def create(client, url="https://www.youtube.com/watch?v=dQw4w9WgXcQ", title=None):
    body = {"url": url}
    if title is not None:
        body["title"] = title
    return client.post("/api/links", json=body, headers=AUTH)


def test_health_needs_no_key(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json()["status"] == "ok"


def test_version_uses_render_commit_without_sign_in(client, monkeypatch):
    from app import version

    sha = "89219b8557fe65bbb114855975d85bd6a03cf766"
    monkeypatch.setenv("RENDER_GIT_COMMIT", sha)
    monkeypatch.setenv("RENDER_GIT_BRANCH", "main")
    monkeypatch.setenv("RENDER_GIT_REPO_SLUG", "Jackkk/links-app")
    version.get_version_info.cache_clear()
    try:
        body = client.get("/api/version").json()
        assert body["commit"] == sha and body["commit_short"] == "89219b8" and body["commit_source"] == "render"
        assert body["commit_url"] == f"https://github.com/Jackkk/links-app/commit/{sha}"
        assert body["version"] == (version.ROOT / "VERSION").read_text().strip()
        assert client.get("/health").json()["commit"] == sha
    finally:
        version.get_version_info.cache_clear()


def test_version_is_unknown_without_metadata(client, monkeypatch):
    from app import version

    monkeypatch.delenv("RENDER_GIT_COMMIT", raising=False)
    monkeypatch.setenv("APP_GIT_COMMIT", "not-a-sha")
    monkeypatch.setattr(version, "_git", lambda *args: None)
    version.get_version_info.cache_clear()
    try:
        body = client.get("/api/version").json()
        assert body["commit"] == "unknown" and body["commit_source"] == "unknown" and body["commit_url"] is None
    finally:
        version.get_version_info.cache_clear()


def test_missing_or_wrong_sign_in_is_401(client):
    assert client.get("/api/links", headers=ANON).status_code == 401
    assert client.get("/api/links", headers={"Authorization": "Bearer lk_nope"}).status_code == 401
    assert client.get("/api/links", headers={"Authorization": "Bearer not.a.jwt"}).status_code == 401
    assert client.get("/api/links", headers={**ANON, "X-API-Key": "nope"}).status_code == 401
    assert client.post("/api/links", json={"url": "https://a.com"}, headers=ANON).status_code == 401
    # Auth is checked before body validation.
    assert client.post("/api/links", json={"url": "bad"}, headers=ANON).status_code == 401
    assert client.delete("/api/links/1", headers=ANON).status_code == 401


def test_create_and_get(client):
    r = create(client, title="Never gonna")
    assert r.status_code == 201
    link = r.json()
    assert set(link) == {"id", "url", "title", "created_at", "updated_at", "video_id", "language",
                         "analysis_status", "analysis_error", "analysis", "project_ids", "source_type", "document",
                         "thumbnail_url", "duration_seconds", "embeddable", "source_word_count"}
    assert link["project_ids"] == []
    assert link["url"] == "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
    assert link["title"] == "Never gonna"
    assert ISO_Z.match(link["created_at"]) and ISO_Z.match(link["updated_at"])

    r = client.get(f"/api/links/{link['id']}", headers=AUTH)
    assert r.status_code == 200
    assert r.json() == link


def test_create_without_title_gives_null(client):
    r = create(client, url="http://example.com/page")
    assert r.status_code == 201
    assert r.json()["title"] is None


def test_create_rejects_non_http_urls(client):
    for bad in ["not a url", "ftp://example.com/file", "javascript:alert(1)", "https://", ""]:
        assert create(client, url=bad).status_code == 422, bad
    assert client.post("/api/links", json={}, headers=AUTH).status_code == 422
    assert client.post("/api/links", json={"url": 123}, headers=AUTH).status_code == 422


def test_list_is_newest_first(client):
    first = create(client, url="https://a.com").json()
    second = create(client, url="https://b.com").json()
    r = client.get("/api/links", headers=AUTH)
    assert r.status_code == 200
    assert [l["id"] for l in r.json()] == [second["id"], first["id"]]


def test_update_partial(client):
    link = create(client, title="old").json()
    time.sleep(1.1)
    r = client.put(f"/api/links/{link['id']}", json={"title": "new"}, headers=AUTH)
    assert r.status_code == 200
    updated = r.json()
    assert updated["title"] == "new"
    assert updated["url"] == link["url"]
    assert updated["created_at"] == link["created_at"]
    assert updated["updated_at"] > link["updated_at"]

    r = client.put(f"/api/links/{link['id']}", json={"url": "https://youtu.be/xyz"}, headers=AUTH)
    assert r.json()["url"] == "https://youtu.be/xyz"
    assert r.json()["title"] == "new"

    r = client.put(f"/api/links/{link['id']}", json={"title": None}, headers=AUTH)
    assert r.json()["title"] is None


def test_update_validation(client):
    link = create(client).json()
    assert client.put(f"/api/links/{link['id']}", json={"url": "mailto:x@y.z"}, headers=AUTH).status_code == 422
    assert client.put(f"/api/links/{link['id']}", json={"url": None}, headers=AUTH).status_code == 422


def test_delete(client):
    link = create(client).json()
    r = client.delete(f"/api/links/{link['id']}", headers=AUTH)
    assert r.status_code == 204
    assert r.content == b""
    assert client.get(f"/api/links/{link['id']}", headers=AUTH).status_code == 404


def test_unknown_id_is_404(client):
    assert client.get("/api/links/9999", headers=AUTH).status_code == 404
    assert client.put("/api/links/9999", json={"title": "x"}, headers=AUTH).status_code == 404
    assert client.delete("/api/links/9999", headers=AUTH).status_code == 404


def test_cors_preflight(client):
    r = client.options(
        "/api/links",
        headers={
            "Origin": "https://example.com",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "X-API-Key, Content-Type",
        },
    )
    assert r.status_code == 200
    assert r.headers["access-control-allow-origin"] in ("*", "https://example.com")
