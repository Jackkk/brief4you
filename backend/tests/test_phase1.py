"""Tests for Phase 1 features: web article extraction, shareable briefs, private RSS feed, demo brief."""
from app import article, gemini
from app.database import SessionLocal
from app.models import Document, Link, Podcast
from .conftest import ANON, login


def test_extract_article_strips_noise_and_reads_title():
    html = b"""
    <html>
      <head><title>Ignored</title><meta property="og:title" content="Energy Storage Guide" /></head>
      <body>
        <nav>Menu Home About</nav>
        <article><h1>Energy Storage</h1><p>Batteries balance renewable grids across four-hour windows.</p></article>
        <script>alert('ignore me')</script>
        <footer>Copyright 2026</footer>
      </body>
    </html>
    """
    extracted = article.extract_article(html)
    assert extracted.title == "Energy Storage Guide"
    assert "Batteries balance renewable grids" in extracted.text
    assert "alert" not in extracted.text
    assert "Copyright" not in extracted.text


def test_web_article_analyze_endpoint(client, monkeypatch):
    monkeypatch.setattr(
        article,
        "fetch_article",
        lambda url: article.ExtractedArticle(title="Clean Blog", text="This is a long enough blog article body about software architecture and systems design."),
    )
    monkeypatch.setattr(
        gemini,
        "generate_document_sections",
        lambda req, prompts, pdf=None: [{"prompt_id": p.id, "title": p.title, "content": f"Summary for {p.title}"} for p in prompts],
    )
    created = client.post("/api/links", json={"url": "https://example.com/blog/arch"})
    assert created.status_code == 201
    link_id = created.json()["id"]
    assert created.json()["source_type"] == "web"

    res = client.post(f"/api/links/{link_id}/analyze")
    assert res.status_code == 200
    body = res.json()
    assert body["analysis_status"] == "done"
    assert body["title"] == "Clean Blog"
    assert len(body["analysis"]["sections"]) >= 1

    # Persists on list
    listed = client.get("/api/links").json()
    assert next(l for l in listed if l["id"] == link_id)["analysis_status"] == "done"


def test_shareable_brief_lifecycle_and_pdf_guard(client, fake_ai):
    yt = client.post("/api/links", json={"url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ"}).json()
    created = client.post(f"/api/links/{yt['id']}/share")
    assert created.status_code == 201
    slug = created.json()["slug"]
    assert created.json()["path"] == f"/s/{slug}"

    # Public read works without auth and never leaks email
    pub = client.get(f"/api/share/{slug}", headers=ANON)
    assert pub.status_code == 200
    data = pub.json()
    assert data["video_id"] == "dQw4w9WgXcQ"
    assert data["analysis"] is not None
    assert "email" not in data

    # Another user cannot revoke it
    bob = login(client, "bob@example.com")
    assert client.delete(f"/api/links/{yt['id']}/share", headers=bob).status_code == 404

    # PDF cannot be shared publicly
    owner_id = client.get("/api/me").json()["id"]
    with SessionLocal() as db:
        pdf_link = Link(user_id=owner_id, url="https://example.com/p.pdf", title="Secret PDF", kind="pdf")
        db.add(pdf_link)
        db.flush()
        db.add(Document(
            link_id=pdf_link.id, user_id=owner_id, filename="p.pdf", storage_key="docs/1/p.pdf",
            size_bytes=100, sha256="b" * 64, page_count=1, pages_read=1, pages_without_text=0,
            text="secret", text_chars=6, text_truncated=False,
        ))
        db.commit()
        pdf_id = pdf_link.id
    assert client.post(f"/api/links/{pdf_id}/share").status_code == 400

    # Revoke makes public read 404
    assert client.delete(f"/api/links/{yt['id']}/share").status_code == 204
    assert client.get(f"/api/share/{slug}", headers=ANON).status_code == 404


def test_private_podcast_rss_feed_and_demo_brief(client, fake_ai):
    # Initially disabled
    assert client.get("/api/podcasts/rss-config").json()["enabled"] is False
    cfg = client.post("/api/podcasts/rss-config").json()
    assert cfg["enabled"] is True and cfg["feed_url"].endswith(".xml")

    # Add a completed podcast for the owner
    owner_id = client.get("/api/me").json()["id"]
    with SessionLocal() as db:
        db.add(Podcast(
            user_id=owner_id, project_name="P", title="Episode One", provider="google", model="m",
            script_model="m", style="narrator", duration_minutes=5, language="en", status="done",
            stage="done", storage_prefix="podcasts/1", audio_key="podcasts/1/ep.mp3",
            audio_size=12345, audio_duration=300.0, sources=[{"title": "Video A"}],
        ))
        db.commit()

    token = cfg["feed_url"].split("/")[-1].removesuffix(".xml")
    xml = client.get(f"/api/podcasts/feed/{token}.xml", headers=ANON)
    assert xml.status_code == 200
    assert "application/rss+xml" in xml.headers["content-type"]
    assert "Episode One" in xml.text
    assert "/api/podcast-audio/" in xml.text

    # Rotate invalidates old token
    cfg2 = client.post("/api/podcasts/rss-config").json()
    assert cfg2["feed_url"] != cfg["feed_url"]
    assert client.get(f"/api/podcasts/feed/{token}.xml", headers=ANON).status_code == 404

    # Revoke disables feed
    assert client.delete("/api/podcasts/rss-config").status_code == 204
    assert client.get("/api/podcasts/rss-config").json()["enabled"] is False

    # Demo brief returns real cached video analysis
    client.post("/api/links", json={"url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ"})
    demo = client.get("/api/demo-brief", headers=ANON).json()
    assert demo["available"] is True
    assert demo["video_id"] == "dQw4w9WgXcQ"
