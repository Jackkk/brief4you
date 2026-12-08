import httpx
import pytest
from google.genai import errors

from app import transcript as transcript_module
from app.errors import AnalysisError
from app.youtube import youtube_video_id

from .conftest import AUTH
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


def test_gemini_bad_or_incomplete_json(client, fake_ai):
    fake_ai.gemini_raw = "not json"
    assert "unexpected answer" in create(client, url=YT).json()["analysis_error"]
    fake_ai.gemini_raw = '{"sections": [{"prompt_id": 999, "content": "x"}]}'
    assert "no answer for" in create(client, url=YT).json()["analysis_error"]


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
    fake_ai.transcript_error = AnalysisError("boom")
    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.json()["analysis_status"] == "error" and r.json()["analysis_error"] == "boom"
    assert [s["title"] for s in r.json()["analysis"]["sections"]] == ["Verdict", "Summary"]

    fake_ai.transcript_error = None
    r = client.post(f"/api/links/{link['id']}/analyze", headers=AUTH)
    assert r.json()["analysis_status"] == "done" and r.json()["analysis_error"] is None


def test_reanalyze_errors(client):
    other = create(client, url="https://example.com").json()
    assert client.post(f"/api/links/{other['id']}/analyze", headers=AUTH).status_code == 400
    assert client.post("/api/links/9999/analyze", headers=AUTH).status_code == 404
    assert client.post(f"/api/links/{other['id']}/analyze").status_code == 401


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
    assert client.get("/api/prompts").status_code == 401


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
    assert (t.text, t.language, t.video_title) == ("Hello world", "en", "Rick")
    assert seen["auth"] == "Bearer fake-transcript-key"
    assert seen["params"]["video_url"] == "dQw4w9WgXcQ" and seen["params"]["format"] == "text"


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
        assert restarted.get("/api/prompts", headers=AUTH).json() == []
