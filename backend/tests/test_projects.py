import httpx

from app import gemini
from app.database import SessionLocal
from app.errors import AnalysisError
from app.models import ProjectLink

from .conftest import login
from .test_api import ISO_Z

YT1 = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
YT2 = "https://youtu.be/9hE5-98ZeCg"


def new_project(client, name="Climate", headers=None):
    r = client.post("/api/projects", json={"name": name}, headers=headers or {})
    assert r.status_code == 201, r.text
    return r.json()


def save(client, url=YT1, project_ids=None, headers=None):
    body = {"url": url}
    if project_ids is not None:
        body["project_ids"] = project_ids
    return client.post("/api/links", json=body, headers=headers or {})


def test_project_crud(client):
    assert client.get("/api/projects").json() == []
    p = new_project(client, "  Climate  ")
    assert set(p) == {"id", "name", "language", "created_at", "updated_at", "link_count", "analysed_link_count",
                      "summary_status", "summary_error", "summary_outdated", "summary"}
    assert p["name"] == "Climate" and ISO_Z.match(p["created_at"])
    assert (p["link_count"], p["summary_status"], p["summary"], p["summary_outdated"]) == (0, "none", None, False)
    new_project(client, "art")
    assert [x["name"] for x in client.get("/api/projects").json()] == ["art", "Climate"]

    assert client.post("/api/projects", json={"name": "climate"}).status_code == 409  # case-insensitive
    assert client.post("/api/projects", json={"name": "  "}).status_code == 422
    assert client.post("/api/projects", json={"name": "x" * 101}).status_code == 422

    r = client.put(f"/api/projects/{p['id']}", json={"name": "Climate 2026"})
    assert r.status_code == 200 and r.json()["name"] == "Climate 2026"
    assert client.put(f"/api/projects/{p['id']}", json={"name": "climate 2026"}).status_code == 200  # itself
    assert client.put(f"/api/projects/{p['id']}", json={"name": "Art"}).status_code == 409
    assert client.get(f"/api/projects/{p['id']}").json()["name"] == "climate 2026"

    assert client.delete(f"/api/projects/{p['id']}").status_code == 204
    assert client.get(f"/api/projects/{p['id']}").status_code == 404


def test_memberships_and_project_listing(client):
    a, b = new_project(client, "A"), new_project(client, "B")
    link1 = save(client, YT1, [a["id"], b["id"], a["id"]]).json()
    assert link1["project_ids"] == sorted([a["id"], b["id"]])
    link2 = save(client, "https://example.com/page").json()
    assert link2["project_ids"] == []

    r = client.post(f"/api/projects/{b['id']}/links", json={"link_ids": [link2["id"], link1["id"]]})
    assert r.status_code == 200 and r.json()["link_count"] == 2 and r.json()["analysed_link_count"] == 1
    assert [x["id"] for x in client.get(f"/api/projects/{b['id']}/links").json()] == [link2["id"], link1["id"]]

    # The multi-select replaces the item's projects.
    r = client.put(f"/api/links/{link1['id']}/projects", json={"project_ids": [b["id"]]})
    assert r.status_code == 200 and r.json()["project_ids"] == [b["id"]]
    assert client.get(f"/api/projects/{a['id']}/links").json() == []
    assert client.put(f"/api/links/{link1['id']}/projects", json={"project_ids": []}).json()["project_ids"] == []

    assert client.delete(f"/api/projects/{b['id']}/links/{link2['id']}").status_code == 204
    assert client.delete(f"/api/projects/{b['id']}/links/{link2['id']}").status_code == 204  # already out
    assert client.get(f"/api/projects/{b['id']}").json()["link_count"] == 0
    assert client.get(f"/api/links/{link2['id']}").status_code == 200  # still in the library


def test_add_link_to_several_projects_at_once(client, fake_ai):
    a, b, c = new_project(client, "A"), new_project(client, "B"), new_project(client, "C")
    fake_ai.transcript_error = AnalysisError("No transcript for this video")
    link = save(client, YT1, [a["id"]]).json()
    assert link["analysis_status"] == "error"
    calls = (fake_ai.transcript_calls, len(fake_ai.requests))

    url = f"/api/links/{link['id']}/projects"
    r = client.post(url, json={"project_ids": [c["id"], b["id"], c["id"]]})
    assert r.status_code == 200
    assert r.json()["project_ids"] == sorted([a["id"], b["id"], c["id"]])  # A kept, B and C added
    assert client.post(url, json={"project_ids": [b["id"]]}).json()["project_ids"] == sorted(
        [a["id"], b["id"], c["id"]])  # idempotent
    assert client.post(url, json={"project_ids": []}).json()["project_ids"] == sorted([a["id"], b["id"], c["id"]])
    # Never (re)runs the analysis, even for an item in error.
    assert (fake_ai.transcript_calls, len(fake_ai.requests)) == calls
    assert client.get(f"/api/links/{link['id']}").json()["analysis_status"] == "error"
    with SessionLocal() as db:
        assert db.query(ProjectLink).count() == 3


def test_add_link_to_projects_is_all_or_nothing(client):
    a, b = new_project(client, "A"), new_project(client, "B")
    link = save(client, YT1, [a["id"]]).json()
    bob = login(client, "bob@example.com")
    bobs = new_project(client, "Bob's", headers=bob)
    bobs_link = save(client, YT2, headers=bob).json()

    url = f"/api/links/{link['id']}/projects"
    assert client.post(url, json={"project_ids": [b["id"], 999]}).status_code == 404
    assert client.post(url, json={"project_ids": [b["id"], bobs["id"]]}).status_code == 404  # someone else's
    assert client.get(f"/api/links/{link['id']}").json()["project_ids"] == [a["id"]]  # B was not added
    assert client.get(f"/api/projects/{b['id']}").json()["link_count"] == 0
    assert client.post("/api/links/999/projects", json={"project_ids": [b["id"]]}).status_code == 404
    assert client.post(f"/api/links/{bobs_link['id']}/projects", json={"project_ids": [b["id"]]}).status_code == 404
    assert client.post(f"/api/links/{link['id']}/projects", json={"project_ids": [bobs["id"]]},
                       headers=bob).status_code == 404  # bob can't touch my link
    assert client.get(f"/api/projects/{bobs['id']}", headers=bob).json()["link_count"] == 0


def test_share_adds_projects_without_removing_others(client):
    a, b = new_project(client, "A"), new_project(client, "B")
    first = save(client, YT1, [a["id"]])
    assert first.status_code == 201
    # Same video, another URL form, shared to project B: the existing link is returned and keeps A.
    again = save(client, "https://youtu.be/dQw4w9WgXcQ?t=42", [b["id"]])
    assert again.status_code == 200
    assert again.json()["id"] == first.json()["id"]
    assert again.json()["project_ids"] == sorted([a["id"], b["id"]])
    assert save(client, YT1).json()["project_ids"] == sorted([a["id"], b["id"]])  # no project_ids: unchanged
    assert len(client.get("/api/links").json()) == 1


def test_invalid_ids_change_nothing(client):
    a = new_project(client, "A")
    assert save(client, YT1, [a["id"], 999]).status_code == 404
    assert client.get("/api/links").json() == []  # the link was not created either

    link = save(client, YT1, [a["id"]]).json()
    r = client.put(f"/api/links/{link['id']}/projects", json={"project_ids": [999]})
    assert r.status_code == 404
    assert client.get(f"/api/links/{link['id']}").json()["project_ids"] == [a["id"]]
    assert client.post(f"/api/projects/{a['id']}/links", json={"link_ids": [link["id"], 999]}).status_code == 404
    assert client.post("/api/projects/999/links", json={"link_ids": [link["id"]]}).status_code == 404
    assert client.put("/api/links/999/projects", json={"project_ids": []}).status_code == 404


def test_projects_are_private(client):
    mine = new_project(client, "Mine")
    my_link = save(client, YT1, [mine["id"]]).json()
    bob = login(client, "bob@example.com")
    bobs = new_project(client, "Mine", headers=bob)  # same name is fine for another user
    bobs_link = save(client, YT2, headers=bob).json()

    assert [p["id"] for p in client.get("/api/projects", headers=bob).json()] == [bobs["id"]]
    pid = mine["id"]
    assert client.get(f"/api/projects/{pid}", headers=bob).status_code == 404
    assert client.put(f"/api/projects/{pid}", json={"name": "x"}, headers=bob).status_code == 404
    assert client.delete(f"/api/projects/{pid}", headers=bob).status_code == 404
    assert client.get(f"/api/projects/{pid}/links", headers=bob).status_code == 404
    assert client.post(f"/api/projects/{pid}/summary", headers=bob).status_code == 404
    assert client.delete(f"/api/projects/{pid}/links/{my_link['id']}", headers=bob).status_code == 404
    # Nobody can put someone else's item in their project, or their item in someone else's project.
    r = client.post(f"/api/projects/{bobs['id']}/links", json={"link_ids": [my_link["id"]]}, headers=bob)
    assert r.status_code == 404
    assert save(client, YT2, [mine["id"]], headers=bob).status_code == 404
    assert client.put(f"/api/links/{bobs_link['id']}/projects", json={"project_ids": [pid]},
                      headers=bob).status_code == 404
    assert client.get(f"/api/projects/{pid}").json()["link_count"] == 1


def test_deleting_a_project_keeps_links_and_deleting_a_link_leaves_projects(client):
    a = new_project(client, "A")
    keep = save(client, YT1, [a["id"]]).json()
    gone = save(client, YT2, [a["id"]]).json()
    assert client.delete(f"/api/links/{gone['id']}").status_code == 204
    assert client.get(f"/api/projects/{a['id']}").json()["link_count"] == 1
    assert client.delete(f"/api/projects/{a['id']}").status_code == 204
    assert client.get(f"/api/links/{keep['id']}").json()["project_ids"] == []
    with SessionLocal() as db:
        assert db.query(ProjectLink).count() == 0


def test_summary_needs_analysed_items(client, fake_ai):
    a = new_project(client, "A")
    r = client.post(f"/api/projects/{a['id']}/summary")
    assert r.status_code == 400 and "nothing to summarise" in r.json()["detail"]
    save(client, "https://example.com/article", [a["id"]])
    assert client.post(f"/api/projects/{a['id']}/summary").status_code == 400
    fake_ai.transcript_error = AnalysisError("No transcript for this video")
    save(client, YT1, [a["id"]])  # saved, analysis in error
    assert client.post(f"/api/projects/{a['id']}/summary").status_code == 400
    assert fake_ai.project_requests == []  # Gemini never called, nothing analysed implicitly
    assert client.get(f"/api/projects/{a['id']}").json()["summary_status"] == "none"


def test_summary_generation_and_outdated(client, fake_ai):
    a = new_project(client, "A")
    save(client, YT1, [a["id"]])
    other = save(client, "https://example.com/article", [a["id"]]).json()
    calls_before = len(fake_ai.requests)

    p = client.post(f"/api/projects/{a['id']}/summary").json()
    assert p["summary_status"] == "done" and p["summary_outdated"] is False and p["summary_error"] is None
    s = p["summary"]
    assert s["content"] == "Combined summary #1" and s["link_count"] == 1 and s["language"] == "en"
    assert s["input_truncated"] is False and ISO_Z.match(s["generated_at"]) and s["model"]
    assert len(fake_ai.requests) == calls_before + 1  # only the summary call: no video re-analysed
    request = fake_ai.project_requests[0]
    assert "Output language: English" in request and "**Summary** answer" in request
    assert "Transcript of" not in request  # built from the saved analyses, not transcripts
    assert client.get("/api/projects").json()[0]["summary_outdated"] is False

    # Membership changes make it outdated...
    client.delete(f"/api/projects/{a['id']}/links/{other['id']}")
    assert client.get(f"/api/projects/{a['id']}").json()["summary_outdated"] is True
    p = client.post(f"/api/projects/{a['id']}/summary").json()
    assert p["summary_outdated"] is False and p["summary"]["content"] == "Combined summary #2"
    # ... and so does a regenerated video analysis (admin Re-analyze).
    link = save(client, YT2, [a["id"]]).json()
    client.post(f"/api/projects/{a['id']}/summary")
    client.post(f"/api/links/{link['id']}/analyze")
    assert client.get(f"/api/projects/{a['id']}").json()["summary_outdated"] is True


def test_summary_error_keeps_previous_result(client, fake_ai):
    a = new_project(client, "A")
    save(client, YT1, [a["id"]])
    first = client.post(f"/api/projects/{a['id']}/summary").json()["summary"]
    fake_ai.gemini_error = httpx.ConnectError("down")
    p = client.post(f"/api/projects/{a['id']}/summary")
    assert p.status_code == 200
    p = p.json()
    assert p["summary_status"] == "error" and "Could not reach Google Gemini" in p["summary_error"]
    assert p["summary"] == first and p["summary_outdated"] is False
    fake_ai.gemini_error = None
    fake_ai.gemini_raw = "not json"
    assert "unexpected answer" in client.post(f"/api/projects/{a['id']}/summary").json()["summary_error"]
    # Valid 200 response with empty summary succeeds cleanly without error.
    fake_ai.gemini_raw = '{"summary": ""}'
    ok = client.post(f"/api/projects/{a['id']}/summary").json()
    assert ok["summary_status"] == "done" and ok["summary_error"] is None


def test_summary_is_per_language_and_not_counted_in_daily_limit(client, fake_ai):
    bob = login(client, "bob@example.com")
    a = new_project(client, "A", headers=bob)
    save(client, YT1, [a["id"]], headers=bob)
    used = client.get("/api/me", headers=bob).json()["analyses_today"]
    assert client.post(f"/api/projects/{a['id']}/summary", headers=bob).json()["summary_status"] == "done"
    assert client.get("/api/me", headers=bob).json()["analyses_today"] == used

    client.patch("/api/me", json={"language": "fr"}, headers=bob)
    client.put(f"/api/projects/{a['id']}", json={"name": "A", "language": "fr"}, headers=bob)
    p = client.get(f"/api/projects/{a['id']}", headers=bob).json()
    assert (p["summary_status"], p["summary"]) == ("none", None)  # no French summary yet
    p = client.post(f"/api/projects/{a['id']}/summary", headers=bob).json()
    assert p["summary"]["language"] == "fr" and "Output language: French" in fake_ai.project_requests[-1]
    client.patch("/api/me", json={"language": "en"}, headers=bob)
    client.put(f"/api/projects/{a['id']}", json={"name": "A", "language": "en"}, headers=bob)
    p = client.get(f"/api/projects/{a['id']}", headers=bob).json()
    assert p["summary"]["content"] == "Combined summary #1" and p["summary_outdated"] is False


def test_change_during_generation_shows_outdated(client, fake_ai, monkeypatch):
    a = new_project(client, "A")
    save(client, YT1, [a["id"]])
    late = save(client, YT2).json()
    real = gemini.generate_project_summary

    def slow_summary(*args, **kwargs):
        with SessionLocal() as db:  # another request adds an item while Gemini is writing
            db.add(ProjectLink(project_id=a["id"], link_id=late["id"]))
            db.commit()
        return real(*args, **kwargs)

    monkeypatch.setattr(gemini, "generate_project_summary", slow_summary)
    p = client.post(f"/api/projects/{a['id']}/summary").json()
    assert p["summary_status"] == "done" and p["link_count"] == 2
    assert p["summary"]["link_count"] == 1 and p["summary_outdated"] is True


def test_long_inputs_are_shortened(monkeypatch):
    monkeypatch.setattr(gemini, "MAX_PROJECT_INPUT_CHARS", 100)
    items = [gemini.ProjectItem("one", "a" * 30), gemini.ProjectItem("two", "b" * 200)]
    request, truncated = gemini.build_project_request("P", items, "fr")
    assert truncated and "a" * 30 in request and "b" * 51 not in request and "[…shortened]" in request
    request, truncated = gemini.build_project_request("P", items[:1], "en")
    assert not truncated and "[…shortened]" not in request
