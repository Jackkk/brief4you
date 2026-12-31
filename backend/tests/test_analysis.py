import httpx
import pytest
from fastapi.testclient import TestClient
from google.genai import errors
from sqlalchemy import text

from app import gemini, transcript as transcript_module
from app.database import Base, engine
from app.errors import AnalysisError
from app.main import app
from app.youtube import youtube_video_id

from .conftest import ANON, AUTH, login
from .test_api import ISO_Z, create

YT = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"


def prompts(client):
    return client.get("/api/prompts", headers=AUTH).json()


# ---------- YouTube URL detection ----------


@pytest.mark.parametrize(
    "url",
    [
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://youtube.com/watch?feature=share&v=dQw4w9WgXcQ&t=42",
        "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://youtu.be/dQw4w9WgXcQ?si=abc",
        "https://www.youtube.com/shorts/dQw4w9WgXcQ",
        "http://music.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/live/dQw4w9WgXcQ",
    ],
)
def test_youtube_urls_are_recognised(url):
    assert youtube_video_id(url) == "dQw4w9WgXcQ"


@pytest.mark.parametrize(
    "url",
    [
        "https://example.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/@TED",
        "https://www.youtube.com/watch?v=short",
        "https://www.youtube.com/playlist?list=PL123",
        "https://notyoutube.com/watch?v=dQw4w9WgXcQ",
    ],
)
def test_other_urls_are_not_youtube(url):
    assert youtube_video_id(url) is None


# ---------- Analysis when creating a link ----------


def test_non_youtube_link_is_not_analysed(client, fake_ai):
    link = create(client, url="https://example.com/article").json()
    assert link["analysis_status"] == "none"
    assert link["analysis_error"] is None and link["analysis"] is None
    assert fake_ai.transcript_calls == 0


def test_youtube_link_is_analysed_with_enabled_prompts_in_order(client, fake_ai):
    r = create(client, url=YT)
    assert r.status_code == 201
    link = r.json()
    assert link["analysis_status"] == "done"
    assert link["analysis_error"] is None
    analysis = link["analysis"]
    assert analysis["model"] == "gemini-3.5-flash-lite"
    assert ISO_Z.match(analysis["generated_at"])
    titles = [s["title"] for s in analysis["sections"]]
    assert titles == ["Summary", "Main insights", "Conclusion"]
    assert analysis["sections"][0] == {
        "prompt_id": prompts(client)[0]["id"],
        "title": "Summary",
        "content": "**Summary** answer",
    }
    assert "Transcript of dQw4w9WgXcQ" in fake_ai.requests[0]
    # title filled from the YouTube video title; the GET returns the same thing
    assert link["title"] == "Fake video title"
    assert client.get(f"/api/links/{link['id']}", headers=AUTH).json() == link


def test_user_title_is_kept(client):
    assert create(client, url=YT, title="Mine").json()["title"] == "Mine"


def test_transcript_error_still_saves_the_link(client, fake_ai):
    fake_ai.transcript_error = AnalysisError("This video has no captions/transcript, so it cannot be analysed.")
    r = create(client, url=YT)
    assert r.status_code == 201
    link = r.json()
    assert link["analysis_status"] == "error"
    assert link["analysis_error"].startswith("This video has no captions")
    assert link["analysis"] is None
    assert len(client.get("/api/links", headers=AUTH).json()) == 1


def test_gemini_api_errors_have_clear_messages(client, fake_ai):
    cases = [
        (errors.ClientError(429, {"error": {"message": "quota"}}), "quota or rate limit"),
        (errors.ClientError(400, {"error": {"message": "API key not valid. Please pass a valid API key."}}), "rejected the API key"),
        (errors.ClientError(404, {"error": {"message": "models/x is not found"}}), "GEMINI_MODEL"),
        (errors.ServerError(503, {"error": {"message": "overloaded"}}), "temporarily unavailable"),
        (httpx.ReadTimeout("slow"), "did not answer"),
    ]
    for exc, expected in cases:
        fake_ai.gemini_error = exc
        link = create(client, url=YT).json()
        assert link["analysis_status"] == "error"
        assert expected in link["analysis_error"], link["analysis_error"]


def test_gemini_retries_transient_errors_up_to_three_attempts(client, monkeypatch):
    calls = []
    sleeps = []

    def flaky(request, **options):
        calls.append(1)
        if len(calls) < 3:
            raise errors.ServerError(503, {"error": {"message": "overloaded"}})
        return '{"sections": [{"prompt_id": 1, "content": "ok"}, {"prompt_id": 2, "content": "ok"}, {"prompt_id": 3, "content": "ok"}]}'

    monkeypatch.setattr(gemini, "call_gemini", flaky)
    monkeypatch.setattr(gemini, "_sleep", sleeps.append)

    res = gemini._ask("hello")
    assert '"sections"' in res
    assert len(calls) == 3
    assert sleeps == list(gemini.RETRY_BACKOFF_SECONDS)


def test_gemini_stops_after_three_failed_transient_attempts(monkeypatch):
    calls = []

    def always_timeout(request, **options):
        calls.append(1)
        raise httpx.ReadTimeout("slow")

    monkeypatch.setattr(gemini, "call_gemini", always_timeout)
    monkeypatch.setattr(gemini, "_sleep", lambda _s: None)

    with pytest.raises(AnalysisError) as exc_info:
        gemini._ask("hello")
    assert exc_info.value.code == "provider_timeout"
    assert len(calls) == 3


def test_gemini_does_not_retry_permanent_errors(monkeypatch):
    calls = []

    def bad_key(request, **options):
        calls.append(1)
        raise errors.ClientError(401, {"error": {"message": "API key invalid"}})

    monkeypatch.setattr(gemini, "call_gemini", bad_key)
    monkeypatch.setattr(gemini, "_sleep", lambda _s: None)

    with pytest.raises(AnalysisError) as exc_info:
        gemini._ask("hello")
    assert exc_info.value.code == "provider_rejected"
    assert len(calls) == 1


def test_gemini_bad_or_incomplete_json(client, fake_ai):
    fake_ai.gemini_raw = "not json"
    assert "unexpected answer" in create(client, url=YT).json()["analysis_error"]

    # Valid 200 responses with empty or missing prompt answers succeed without an error.
    fake_ai.gemini_raw = '{"sections": [{"prompt_id": 999, "content": "x"}]}'
    link = create(client, url=YT).json()
    assert link["analysis_status"] == "done"
    assert link["analysis_error"] is None

    fake_ai.gemini_raw = ""
    link_empty = create(client, url="https://www.youtube.com/watch?v=9bZkp7q19f0").json()
    assert link_empty["analysis_status"] == "done"
    assert link_empty["analysis_error"] is None
    assert link_empty["analysis"]["sections"] == []


def test_missing_keys(client, fake_ai, monkeypatch):
    monkeypatch.delenv("TRANSCRIPT_API_KEY")
    assert "TRANSCRIPT_API_KEY is not set" in create(client, url=YT).json()["analysis_error"]
    monkeypatch.setenv("TRANSCRIPT_API_KEY", "x")
    monkeypatch.delenv("GEMINI_API_KEY")
    assert "GEMINI_API_KEY is not set" in create(client, url=YT).json()["analysis_error"]
    assert fake_ai.transcript_calls == 0  # no credit wasted


def test_no_enabled_prompts(client, fake_ai):
    for p in prompts(client):
        client.put(f"/api/prompts/{p['id']}", json={"enabled": False}, headers=AUTH)
    assert "No enabled prompts" in create(client, url=YT).json()["analysis_error"]


def test_reanalyze_uses_current_prompts(client, fake_ai):
    link = create(client, url=YT).json()
    first, second, third = prompts(client)
    client.put(f"/api/prompts/{second['id']}", json={"enabled": False}, headers=AUTH)
    client.put(f"/api/prompts/{third['id']}", json={"position": 0, "title": "Verdict"}, headers=AUTH)

    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.status_code == 200
    assert [s["title"] for s in r.json()["analysis"]["sections"]] == ["Verdict", "Summary"]

    # A failed re-analysis reports the error but keeps the previous good result.
    fake_ai.gemini_error = AnalysisError("boom")
    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.json()["analysis_status"] == "error" and r.json()["analysis_error"] == "boom"
    assert [s["title"] for s in r.json()["analysis"]["sections"]] == ["Verdict", "Summary"]

    fake_ai.gemini_error = None
    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.json()["analysis_status"] == "done" and r.json()["analysis_error"] is None


def test_reanalyze_errors(client):
    other = create(client, url="https://example.com").json()
    # Ordinary web links are now supported via article extraction (returns 200 with status done/error).
    assert client.post(f"/api/links/{other['id']}/analyze", headers=AUTH).status_code == 200
    assert client.post("/api/links/9999/analyze", headers=AUTH).status_code == 404
    assert client.post(f"/api/links/{other['id']}/analyze", headers=ANON).status_code == 401


def test_changing_url_clears_analysis_and_delete_removes_it(client):
    link = create(client, url=YT).json()
    r = client.put(f"/api/links/{link['id']}", json={"title": "x"}, headers=AUTH)
    assert r.json()["analysis_status"] == "done"
    r = client.put(f"/api/links/{link['id']}", json={"url": "https://youtu.be/aaaaaaaaaaa"}, headers=AUTH)
    assert r.json()["analysis_status"] == "none"
    assert client.delete(f"/api/links/{link['id']}", headers=AUTH).status_code == 204


# ---------- Prompts API ----------


def test_default_prompts_are_seeded(client):
    data = prompts(client)
    assert [p["title"] for p in data] == ["Summary", "Main insights", "Conclusion"]
    assert all(p["enabled"] for p in data)
    assert set(data[0]) == {"id", "title", "instruction", "position", "enabled"}


def test_prompt_crud(client):
    r = client.post("/api/prompts", json={"title": " Quotes ", "instruction": "List 3 quotes."}, headers=AUTH)
    assert r.status_code == 201
    p = r.json()
    assert p["title"] == "Quotes" and p["enabled"] is True
    assert p["position"] > max(x["position"] for x in prompts(client) if x["id"] != p["id"])

    r = client.put(f"/api/prompts/{p['id']}", json={"instruction": "List 5 quotes.", "enabled": False}, headers=AUTH)
    assert r.json()["instruction"] == "List 5 quotes." and r.json()["enabled"] is False and r.json()["title"] == "Quotes"

    assert client.delete(f"/api/prompts/{p['id']}", headers=AUTH).status_code == 204
    assert p["id"] not in [x["id"] for x in prompts(client)]
    assert client.delete(f"/api/prompts/{p['id']}", headers=AUTH).status_code == 404
    assert client.put(f"/api/prompts/{p['id']}", json={"title": "x"}, headers=AUTH).status_code == 404


def test_prompt_validation_and_auth(client):
    assert client.post("/api/prompts", json={"title": "", "instruction": "x"}, headers=AUTH).status_code == 422
    assert client.post("/api/prompts", json={"title": "x"}, headers=AUTH).status_code == 422
    pid = prompts(client)[0]["id"]
    assert client.put(f"/api/prompts/{pid}", json={"title": None}, headers=AUTH).status_code == 422
    assert client.put(f"/api/prompts/{pid}", json={"instruction": "  "}, headers=AUTH).status_code == 422
    assert client.get("/api/prompts", headers=ANON).status_code == 401


# ---------- TranscriptAPI client (HTTP mocked with httpx.MockTransport) ----------


def fetch_with(handler):
    client = httpx.Client(transport=httpx.MockTransport(handler))
    return transcript_module.fetch_transcript("dQw4w9WgXcQ", client=client)


def test_transcript_success_request_format():
    seen = {}

    def handler(request):
        seen["auth"] = request.headers["Authorization"]
        seen["params"] = dict(request.url.params)
        return httpx.Response(200, json={
            "video_id": "dQw4w9WgXcQ", "language": "en", "transcript": "Hello world",
            "metadata": {"title": "Rick"},
        })

    t = fetch_with(handler)
    assert (t.text, t.language, t.video_title, t.segments) == ("Hello world", "en", "Rick", None)
    assert seen["auth"] == "Bearer fake-transcript-key"
    assert seen["params"]["video_url"] == "dQw4w9WgXcQ" and seen["params"]["format"] == "json"
    assert seen["params"]["include_timestamp"] == "true"


def test_transcript_timestamped_segments_and_metadata():
    def handler(request):
        return httpx.Response(200, json={
            "video_id": "dQw4w9WgXcQ", "language": "en", "length_seconds": 213,
            "transcript": [{"text": "Never  gonna", "start": 4.12, "duration": 3.85},
                           {"text": "Hello", "start": 0.0, "duration": 4.12},
                           {"text": "no time"}, {"text": "", "start": 9}, "junk"],
            "metadata": {"title": "Rick", "author_name": "RA", "thumbnail_url": "https://i.ytimg.com/vi/x/hqdefault.jpg"},
        })

    t = fetch_with(handler)
    assert t.segments == [{"start_seconds": 0.0, "duration_seconds": 4.12, "text": "Hello"},
                          {"start_seconds": 4.12, "duration_seconds": 3.85, "text": "Never gonna"}]
    assert t.text == "Hello Never gonna"  # segments without a time are dropped, times are never invented
    assert (t.length_seconds, t.author_name, t.thumbnail_url) == (213, "RA", "https://i.ytimg.com/vi/x/hqdefault.jpg")


@pytest.mark.parametrize("status, body, code", [
    (401, {"detail": "bad"}, "provider_rejected"),
    (404, {"detail": "x", "code": "no_captions"}, "no_captions"),
    (404, {"detail": "x", "code": "age_restricted"}, "video_unavailable"),
    (429, {"detail": "slow"}, "provider_rate_limited"),
    (503, {"detail": "down"}, "provider_unavailable"),
])
def test_transcript_error_codes(status, body, code):
    with pytest.raises(AnalysisError) as info:
        fetch_with(lambda request: httpx.Response(status, json=body))
    assert info.value.code == code


@pytest.mark.parametrize(
    "status, body, headers, expected",
    [
        (401, {"detail": "Invalid API key"}, {}, "rejected the API key"),
        (402, {"detail": {"message": "You've run out of credits.", "reason": "insufficient_credits"}}, {}, "run out of credits"),
        (404, {"detail": "No transcript", "code": "no_captions"}, {}, "has no captions"),
        (404, {"detail": "x", "code": "video_unavailable"}, {}, "private"),
        (404, {"detail": "x", "code": "age_restricted"}, {}, "age-restricted"),
        (404, {"detail": "Something new", "code": "new_code"}, {}, "Something new"),
        (429, {"detail": "slow down"}, {"Retry-After": "7"}, "Try again in 7 seconds"),
        (503, {"detail": "down"}, {}, "temporarily unavailable"),
        (500, {"detail": "boom"}, {}, "HTTP 500"),
        (200, {"transcript": ""}, {}, "has no captions"),
    ],
)
def test_transcript_errors(status, body, headers, expected):
    with pytest.raises(AnalysisError, match=expected):
        fetch_with(lambda request: httpx.Response(status, json=body, headers=headers))


def test_transcript_timeout_and_missing_key(monkeypatch):
    def slow(request):
        raise httpx.ReadTimeout("slow", request=request)

    with pytest.raises(AnalysisError, match="did not answer"):
        fetch_with(slow)
    monkeypatch.delenv("TRANSCRIPT_API_KEY")
    with pytest.raises(AnalysisError, match="TRANSCRIPT_API_KEY is not set"):
        fetch_with(slow)


def test_deleted_prompts_are_not_recreated_on_restart(client):
    from fastapi.testclient import TestClient

    from app.main import app

    for p in prompts(client):
        client.delete(f"/api/prompts/{p['id']}", headers=AUTH)
    with TestClient(app) as restarted:  # runs the startup code again
        assert restarted.get("/api/prompts", headers=client.headers).json() == []


# ---------- Same video shared twice ----------


def test_same_video_in_other_url_forms_returns_saved_analysis(client, fake_ai):
    first = create(client, url=YT)
    assert first.status_code == 201
    assert len(fake_ai.requests) == 1

    for url in ["https://youtu.be/dQw4w9WgXcQ?si=x", "https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=42",
                "https://www.youtube.com/shorts/dQw4w9WgXcQ"]:
        again = create(client, url=url)
        assert again.status_code == 200  # existing link, not a new one
        assert again.json() == first.json()

    assert fake_ai.transcript_calls == 1 and len(fake_ai.requests) == 1  # no second TranscriptAPI / Gemini call
    assert len(client.get("/api/links", headers=AUTH).json()) == 1
    # Another video or a non-YouTube URL still creates a new link.
    assert create(client, url="https://youtu.be/9hE5-98ZeCg").status_code == 201
    assert create(client, url="https://example.com").status_code == 201
    assert create(client, url="https://example.com").status_code == 201


def test_same_video_after_error_is_reanalysed_on_the_existing_link(client, fake_ai):
    fake_ai.transcript_error = AnalysisError("TranscriptAPI rate limit reached.")
    first = create(client, url=YT).json()
    assert first["analysis_status"] == "error"

    fake_ai.transcript_error = None
    again = create(client, url="https://youtu.be/dQw4w9WgXcQ")
    assert again.status_code == 200
    assert again.json()["id"] == first["id"] and again.json()["analysis_status"] == "done"
    assert fake_ai.transcript_calls == 2
    assert len(client.get("/api/links", headers=AUTH).json()) == 1


def test_reanalyze_button_still_forces_a_new_analysis(client, fake_ai):
    link = create(client, url=YT).json()
    client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert len(fake_ai.requests) == 2  # Gemini is asked again
    assert fake_ai.transcript_calls == 1  # but the saved transcript is reused


def test_editing_the_url_updates_the_video_lookup(client, fake_ai):
    link = create(client, url=YT).json()
    client.put(f"/api/links/{link['id']}", json={"url": "https://youtu.be/9hE5-98ZeCg"}, headers=AUTH)
    assert create(client, url=YT).status_code == 201  # the old video is no longer saved
    r = create(client, url="https://www.youtube.com/watch?v=9hE5-98ZeCg")
    assert r.status_code == 200 and r.json()["id"] == link["id"]


def test_startup_upgrades_old_database(fake_ai):
    # A database from before sign-in existed (like the one on Neon): no users, analyses stored per link.
    Base.metadata.drop_all(bind=engine)
    with engine.begin() as conn:
        conn.execute(text("CREATE TABLE links (id INTEGER PRIMARY KEY, url TEXT NOT NULL, title VARCHAR(500), "
                          "created_at DATETIME NOT NULL, updated_at DATETIME NOT NULL)"))
        conn.execute(text("CREATE TABLE link_analyses (id INTEGER PRIMARY KEY, link_id INTEGER NOT NULL UNIQUE, "
                          "status VARCHAR(20) NOT NULL, error TEXT, model VARCHAR(100), "
                          "generated_at DATETIME NOT NULL, sections JSON NOT NULL)"))
        conn.execute(text("INSERT INTO links VALUES (1, 'https://youtu.be/dQw4w9WgXcQ', 'Old', "
                          "'2026-01-01 00:00:00', '2026-01-01 00:00:00'), "
                          "(2, 'https://example.com', NULL, '2026-01-02 00:00:00', '2026-01-02 00:00:00'), "
                          "(3, 'https://youtu.be/9hE5-98ZeCg', NULL, '2026-01-03 00:00:00', '2026-01-03 00:00:00')"))
        conn.execute(text(
            "INSERT INTO link_analyses VALUES (1, 1, 'error', 'Gemini timeout', 'gemini-old', '2026-01-01 00:00:00', "
            "'[{\"prompt_id\": 1, \"title\": \"Résumé\", \"content\": \"La vidéo est sur le sujet et les idées.\"}]'), "
            "(2, 3, 'error', 'No transcript', NULL, '2026-01-03 00:00:00', '[]')"))
    with TestClient(app) as c:
        with engine.connect() as conn:
            assert conn.execute(text("SELECT id, video_id, user_id FROM links ORDER BY id")).all() == [
                (1, "dQw4w9WgXcQ", None), (2, None, None), (3, "9hE5-98ZeCg", None)]
        # Nobody else sees the old links; the owner gets them at first sign-in.
        assert c.get("/api/links", headers=login(c, "someone@example.com")).json() == []
        owner = login(c)
        old = {l["id"]: l for l in c.get("/api/links", headers=owner).json()}
        assert sorted(old) == [1, 2, 3]
        # The previous good result was copied into the shared table (its language guessed: French).
        assert old[1]["analysis_status"] == "done" and old[1]["language"] == "fr"
        assert old[1]["analysis"]["model"] == "gemini-old" and old[1]["analysis"]["language"] == "fr"
        assert old[3]["analysis_status"] == "none" and old[2]["analysis_status"] == "none"
        assert fake_ai.requests == []
        # The never-analysed old link is reused and analysed now.
        c.headers.update(owner)
        r = create(c, url="https://www.youtube.com/watch?v=9hE5-98ZeCg")
    with TestClient(app):  # second start: migrations are a no-op
        pass
    assert r.status_code == 200 and r.json()["id"] == 3 and r.json()["analysis_status"] == "done"


# ---------- Saved transcripts ----------


def test_transcript_is_saved_but_not_in_link_json(client, fake_ai):
    link = create(client, url=YT).json()
    assert "transcript" not in str(link).lower()
    assert all("transcript" not in str(l).lower() for l in client.get("/api/links", headers=AUTH).json())

    r = client.get(f"/api/links/{link['id']}/transcript", headers=AUTH)
    assert r.status_code == 200
    body = r.json()
    assert body["video_id"] == "dQw4w9WgXcQ" and body["text"] == "Transcript of dQw4w9WgXcQ"
    assert body["language"] == "en" and body["video_title"] == "Fake video title"
    assert ISO_Z.match(body["fetched_at"])
    assert client.get(f"/api/links/{link['id']}/transcript", headers=ANON).status_code == 401


def test_transcript_kept_when_gemini_fails_and_reused(client, fake_ai):
    fake_ai.gemini_error = AnalysisError("Gemini is temporarily unavailable.")
    link = create(client, url=YT).json()
    assert link["analysis_status"] == "error"
    assert client.get(f"/api/links/{link['id']}/transcript", headers=AUTH).status_code == 200

    fake_ai.gemini_error = None
    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.json()["analysis_status"] == "done"
    assert fake_ai.transcript_calls == 1  # no second TranscriptAPI call (no credit used)
    assert "Transcript of dQw4w9WgXcQ" in fake_ai.requests[-1]  # same Gemini input


def test_saved_transcript_works_without_transcript_key(client, fake_ai, monkeypatch):
    link = create(client, url=YT).json()
    monkeypatch.delenv("TRANSCRIPT_API_KEY")
    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.json()["analysis_status"] == "done"


def test_transcript_endpoint_404(client, fake_ai):
    assert client.get("/api/links/9999/transcript", headers=AUTH).status_code == 404
    other = create(client, url="https://example.com").json()
    assert client.get(f"/api/links/{other['id']}/transcript", headers=AUTH).status_code == 404
    fake_ai.transcript_error = AnalysisError("This video has no captions/transcript, so it cannot be analysed.")
    failed = create(client, url=YT).json()
    r = client.get(f"/api/links/{failed['id']}/transcript", headers=AUTH)
    assert r.status_code == 404 and r.json()["detail"] == "No transcript saved for this link"


def test_create_link_analyze_in_background(client, fake_ai):
    # First save returns immediately before analysis runs (status "none"),
    # while FastAPI's BackgroundTasks finishes the analysis right after.
    r = client.post("/api/links", json={"url": YT, "analyze_in_background": True}, headers=AUTH)
    assert r.status_code == 201
    initial = r.json()
    assert initial["analysis_status"] == "none"

    # After the background task completes, GET /api/links/{id} has the full analysis.
    fetched = client.get(f"/api/links/{initial['id']}", headers=AUTH).json()
    assert fetched["analysis_status"] == "done"
    assert fetched["analysis"]["sections"]

    # Adding to a project and podcast queue works on the returned link id.
    proj = client.post("/api/projects", json={"name": "Watch"}, headers=AUTH).json()
    r_proj = client.post(f"/api/links/{initial['id']}/projects", json={"project_ids": [proj["id"]]}, headers=AUTH)
    assert r_proj.status_code == 200
    assert proj["id"] in r_proj.json()["project_ids"]
    r_q = client.post("/api/podcast-queue", json={"link_ids": [initial["id"]]}, headers=AUTH)
    assert r_q.status_code == 200
    assert initial["id"] in r_q.json()["link_ids"]

    # Re-saving when the shared analysis is already done returns "done" immediately.
    r2 = client.post("/api/links", json={"url": YT, "analyze_in_background": True}, headers=AUTH)
    assert r2.status_code == 200
    assert r2.json()["analysis_status"] == "done"
