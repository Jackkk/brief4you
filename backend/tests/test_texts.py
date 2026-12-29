"""Tests for Admin Texts: permissions, seeding, cache/ETag, batch save, history pruning, reset, and SSE broadcast."""
from unittest.mock import patch

from app import events, text_service
from app.database import SessionLocal
from .conftest import login


def test_texts_permissions_and_admin_list(client):
    # Public endpoint works without auth
    pub = client.get("/api/texts?platform=web")
    assert pub.status_code == 200
    assert "ETag" in pub.headers
    assert pub.json()["languages"] == ["en", "fr"]

    # Regular user cannot access admin texts endpoints
    alice = login(client, "alice@example.com")
    assert client.get("/api/admin/texts", headers=alice).status_code == 403
    assert client.put("/api/admin/texts", json={"changes": []}, headers=alice).status_code == 403
    assert client.post("/api/admin/texts/reset", json={"key": "added", "platform": "web", "lang": "en"}, headers=alice).status_code == 403

    # Owner can list all seeded texts
    resp = client.get("/api/admin/texts")
    assert resp.status_code == 200
    data = resp.json()
    assert len(data["items"]) > 500
    platforms = {item["platform"] for item in data["items"]}
    assert {"shared", "web", "extension", "ios"}.issubset(platforms)

    # Promoted admin can also edit texts
    alice_id = client.get("/api/me", headers=alice).json()["id"]
    assert client.patch(f"/api/admin/users/{alice_id}/role", json={"role": "admin"}).status_code == 200
    assert client.get("/api/admin/texts", headers=alice).status_code == 200


def test_texts_etag_caching_batch_save_history_and_reset(client):
    # Ensure clean cache state for this test
    text_service.invalidate_cache()

    # Initial public ETag returns 200, repeating with If-None-Match returns 304
    r1 = client.get("/api/texts?platform=web")
    assert r1.status_code == 200
    etag1 = r1.headers["ETag"]
    r304 = client.get("/api/texts?platform=web", headers={"If-None-Match": etag1})
    assert r304.status_code == 304

    # Batch edit a text and verify SSE notify_all("texts") is triggered
    with patch.object(events, "notify_all") as mock_notify:
        save = client.put(
            "/api/admin/texts",
            json={"changes": [{"key": "added", "platform": "web", "lang": "en", "value": "Saved on {date}"}]},
        )
    assert save.status_code == 200
    body = save.json()
    assert body["updated"] == 1
    assert body["warnings"] == []
    mock_notify.assert_called_once_with("texts")

    # ETag changed and new override is returned
    r2 = client.get("/api/texts?platform=web")
    assert r2.status_code == 200
    assert r2.headers["ETag"] != etag1
    assert r2.json()["overrides"]["en"]["added"] == "Saved on {date}"

    # No-op save does not add history or bump version
    noop = client.put(
        "/api/admin/texts",
        json={"changes": [{"key": "added", "platform": "web", "lang": "en", "value": "Saved on {date}"}]},
    )
    assert noop.status_code == 200
    assert noop.json()["updated"] == 0

    # Removing a placeholder produces a non-blocking warning (save still succeeds)
    warn_save = client.put(
        "/api/admin/texts",
        json={"changes": [{"key": "added", "platform": "web", "lang": "en", "value": "Saved recently"}]},
    )
    assert warn_save.status_code == 200
    assert warn_save.json()["updated"] == 1
    assert warn_save.json()["warnings"][0]["missing"] == ["{date}"]

    # History contains both previous values newest-first
    hist = client.get("/api/admin/texts/history", params={"key": "added", "platform": "web", "lang": "en"})
    assert hist.status_code == 200
    values = [h["value"] for h in hist.json()["items"]]
    assert values[:2] == ["Saved on {date}", "Added {date}"]

    # Reset restores default and records previous value in history
    rst = client.post("/api/admin/texts/reset", json={"key": "added", "platform": "web", "lang": "en"})
    assert rst.status_code == 200
    assert rst.json()["updated"] == 1
    assert rst.json()["value"] == "Added {date}"

    # Override is gone from public bundle
    r3 = client.get("/api/texts?platform=web")
    assert "added" not in r3.json()["overrides"].get("en", {})


def test_texts_history_pruned_to_max(client):
    with SessionLocal() as db:
        for i in range(text_service.MAX_HISTORY_PER_FIELD + 5):
            text_service.apply_batch_updates(
                db,
                [{"key": "added", "platform": "web", "lang": "fr", "value": f"Version {i} {{date}}"}],
                actor="admin@example.com",
            )
        hist = text_service.get_history(db, key="added", platform="web", lang="fr")
        assert len(hist) == text_service.MAX_HISTORY_PER_FIELD
