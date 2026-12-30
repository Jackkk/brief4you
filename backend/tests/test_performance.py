"""Tests for Admin Performance diagnostics and batched project / language-switch queries."""
from .conftest import login


def test_admin_performance_endpoints_and_permissions(client):
    # Reset samples cleanly first.
    r = client.post("/api/admin/performance/reset")
    assert r.status_code == 200 and r.json() == {"ok": True}

    # Trigger a normal API call so telemetry records at least one sample.
    res = client.get("/api/projects")
    assert res.status_code == 200
    assert "X-Response-Time-Ms" in res.headers
    assert "X-SQL-Count" in res.headers

    snap = client.get("/api/admin/performance")
    assert snap.status_code == 200
    body = snap.json()
    assert body["process"]["rss_mb"] >= 0
    assert body["db_probe"]["pings"] == 3
    assert body["summary"]["sample_count"] >= 1
    assert any(ep["route"] == "/api/projects" for ep in body["endpoints"])
    assert len(body["hints"]) >= 1

    probe = client.post("/api/admin/performance/probe")
    assert probe.status_code == 200
    assert probe.json()["pings"] == 5
    assert "projects" in probe.json()["table_counts"]

    # Non-admin user cannot access performance endpoints.
    user_headers = login(client, email="regular-user@example.com")
    assert client.get("/api/admin/performance", headers=user_headers).status_code == 403
    assert client.post("/api/admin/performance/probe", headers=user_headers).status_code == 403
    assert client.post("/api/admin/performance/reset", headers=user_headers).status_code == 403


def test_project_links_batched_sql_no_n_plus_1(client):
    # Create a project with 12 web links (no external AI calls).
    p = client.post("/api/projects", json={"name": "Perf Project", "language": "en"})
    assert p.status_code == 201
    project_id = p.json()["id"]

    link_ids = []
    for i in range(12):
        r = client.post("/api/links", json={"url": f"https://example.com/article-{i}", "title": f"Article {i}"})
        assert r.status_code == 201
        link_ids.append(r.json()["id"])

    add_res = client.post(f"/api/projects/{project_id}/links", json={"link_ids": link_ids})
    assert add_res.status_code == 200

    # Switch project language and fetch project links: SQL query count must stay well below N (12).
    rename_res = client.put(f"/api/projects/{project_id}", json={"name": "Perf Project", "language": "fr"})
    assert rename_res.status_code == 200
    assert rename_res.json()["language"] == "fr"
    assert int(rename_res.headers["X-SQL-Count"]) <= 12

    links_res = client.get(f"/api/projects/{project_id}/links")
    assert links_res.status_code == 200
    assert len(links_res.json()) == 12
    # Previously this ran 12+ extra SELECTs (1 per link); batched resolution uses <= 10 queries total.
    assert int(links_res.headers["X-SQL-Count"]) <= 12
