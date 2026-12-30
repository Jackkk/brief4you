"""Tests for multi-language briefs, project languages, and strict podcast language handling."""
from app import gemini, podcast_script, podcast_voice


def test_env_voice_scoping_does_not_bleed_across_languages(monkeypatch):
    monkeypatch.setenv("FISH_VOICE_NARRATOR", "english_voice_id")
    monkeypatch.setenv("GEMINI_TTS_VOICE_NARRATOR", "fr-fr-custom-9")
    defaults = podcast_voice._env_defaults()
    assert defaults["fish"]["en"]["roles"]["narrator"]["voice_id"] == "english_voice_id"
    assert defaults["fish"]["fr"]["roles"]["narrator"]["voice_id"] != "english_voice_id"
    assert defaults["google"]["fr"]["roles"]["narrator"]["voice_id"] == "fr-fr-custom-9"
    assert defaults["google"]["en"]["roles"]["narrator"]["voice_id"] != "fr-fr-custom-9"


def test_detect_and_fix_foreign_language_podcast_segment(monkeypatch):
    fr_seg = "Dans cette vidéo nous parlons de la manière dont les équipes construisent des produits pour les utilisateurs."
    en_seg = "In this video we talk about how teams build products for their users with clear feedback."
    assert podcast_script.looks_like_other_language(fr_seg, "en") is True
    assert podcast_script.looks_like_other_language(en_seg, "en") is False
    assert podcast_script.looks_like_other_language(en_seg, "fr") is True
    assert podcast_script.looks_like_other_language(fr_seg, "fr") is False

    calls = []

    def fake_translate(sections, target_language):
        calls.append((sections, target_language))
        return [{"prompt_id": s["prompt_id"], "title": s["title"], "content": en_seg} for s in sections]

    monkeypatch.setattr(gemini, "translate_sections", fake_translate)
    result = podcast_script.ensure_script_language(
        [{"speaker": "A", "text": en_seg}, {"speaker": "B", "text": fr_seg}], "en"
    )
    assert len(calls) == 1
    assert calls[0][1] == "en"
    assert result[0]["text"] == en_seg
    assert result[1]["text"] == en_seg


def test_translate_link_brief_and_project_language(client, monkeypatch):
    # Create a YouTube link in English (default)
    r = client.post("/api/links", json={"url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ"})
    assert r.status_code == 201
    link = r.json()
    assert link["analysis"]["language"] == "en"

    calls = []

    def fake_translate(sections, target_language):
        calls.append(target_language)
        return [{"prompt_id": s["prompt_id"], "title": s["title"], "content": f"[{target_language}] {s['content']}"}
                for s in sections]

    monkeypatch.setattr(gemini, "translate_sections", fake_translate)

    # First translate to French calls Gemini and caches
    t1 = client.post(f"/api/links/{link['id']}/translate", json={"language": "fr"})
    assert t1.status_code == 200
    assert t1.json()["analysis"]["language"] == "fr"
    assert "[fr]" in t1.json()["analysis"]["sections"][0]["content"]
    assert calls == ["fr"]

    # Second call returns cached French brief with no extra Gemini call
    t2 = client.post(f"/api/links/{link['id']}/translate", json={"language": "fr"})
    assert t2.status_code == 200
    assert t2.json()["analysis"]["language"] == "fr"
    assert calls == ["fr"]

    # Create project in French, attach link, and verify GET /api/projects/{id}/links shows FR brief
    proj = client.post("/api/projects", json={"name": "FR Project", "language": "fr"}).json()
    assert proj["language"] == "fr"
    client.post(f"/api/projects/{proj['id']}/links", json={"link_ids": [link["id"]]})
    proj_links = client.get(f"/api/projects/{proj['id']}/links").json()
    assert len(proj_links) == 1
    assert proj_links[0]["analysis"]["language"] == "fr"

    # Changing project language does not trigger bulk translation
    updated = client.put(f"/api/projects/{proj['id']}", json={"name": "FR Project", "language": "es-MX"})
    assert updated.status_code == 200
    assert updated.json()["language"] == "es-MX"
    assert calls == ["fr"]


def test_onboarding_and_language_demand_analytics(client):
    # Anonymous demand pings for supported & missing languages
    assert client.post("/api/languages/request", json={"platform": "ios", "lang": "es-MX"}).status_code == 204
    assert client.post("/api/languages/request", json={"platform": "web", "lang": "es-MX"}).status_code == 204
    assert client.post("/api/languages/request", json={"platform": "web", "lang": "fr-FR"}).status_code == 204

    summary = client.get("/api/admin/languages")
    assert summary.status_code == 200
    items = summary.json()["items"]
    assert items[0]["lang_code"] == "es-mx"
    assert items[0]["status"] == "missing"
    assert items[0]["by_platform"]["ios"] == 1
    assert items[0]["by_platform"]["web"] == 1
    assert items[0]["total"] == 2

    # Onboarding completion saves platforms + preferred languages
    me = client.patch(
        "/api/me",
        json={"language": "fr", "preferred_languages": ["fr", "en", "es"],
              "platforms": ["ios", "brave"], "complete_onboarding": True},
    )
    assert me.status_code == 200
    body = me.json()
    assert body["language"] == "fr"
    assert body["preferred_languages"] == ["fr", "en", "es"]
    assert body["platforms"] == ["ios", "brave"]
    assert body["onboarding_completed_at"] is not None
