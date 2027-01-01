"""Tests for RSS discovery (including YouTube channels), 'only new posts' polling, admin policies,
scheduled podcasts (global/per-project, per-day, short post filtering, header prioritization), and messages.
"""
from datetime import timedelta

from app import article, feed_discovery, feed_service, gemini, podcast_worker
from app.database import SessionLocal
from app.models import RssPost, utcnow
from .conftest import login


def _sample_rss_xml(items):
    rows = []
    for guid, title, url, pub_iso, body in items:
        rows.append(
            f"<item><guid>{guid}</guid><title>{title}</title><link>{url}</link>"
            f"<pubDate>{pub_iso}</pubDate><description><![CDATA[{body}]]></description></item>"
        )
    return (
        '<?xml version="1.0" encoding="UTF-8"?>'
        "<rss version=\"2.0\"><channel>"
        "<title>Tech Signals</title><link>https://techsignals.example.com</link>"
        + "".join(rows)
        + "</channel></rss>"
    ).encode("utf-8")


def _sample_yt_atom_xml(channel_id: str, videos):
    entries = []
    for vid, title, pub_iso in videos:
        entries.append(
            f"<entry><id>yt:video:{vid}</id><yt:videoId>{vid}</yt:videoId><title>{title}</title>"
            f"<link rel=\"alternate\" href=\"https://www.youtube.com/watch?v={vid}\"/>"
            f"<published>{pub_iso}</published>"
            f"<media:group><media:description>Deep dive into {title}</media:description></media:group></entry>"
        )
    return (
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" '
        'xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">'
        f"<title>Fireship Test</title><link rel=\"alternate\" href=\"https://www.youtube.com/channel/{channel_id}\"/>"
        + "".join(entries)
        + "</feed>"
    ).encode("utf-8")


def test_youtube_channel_and_website_rss_discovery(monkeypatch):
    cid = "UCsBjURrPoezykLs9EqgamOA"
    now = utcnow()
    yt_xml = _sample_yt_atom_xml(cid, [("dQw4w9WgXcQ", "100 Seconds of Rust", now.isoformat())])
    blog_xml = _sample_rss_xml([("g1", "Old Post", "https://blog.example.com/p1", (now - timedelta(days=1)).isoformat(), "Body " * 50)])

    def fake_safe_get(url, resolver=None, transport=None, total_seconds=18.0):
        if "youtube.com/@fireship" in url:
            html = f'<html><head><link rel="alternate" type="application/rss+xml" href="https://www.youtube.com/feeds/videos.xml?channel_id={cid}"></head></html>'
            return url, "text/html", html.encode("utf-8")
        if f"channel_id={cid}" in url:
            return url, "application/atom+xml", yt_xml
        if url == "https://blog.example.com":
            html = '<html><head><link rel="alternate" type="application/rss+xml" href="/feed.xml" /></head></html>'
            return url, "text/html", html.encode("utf-8")
        if url == "https://blog.example.com/feed.xml":
            return url, "application/rss+xml", blog_xml
        raise AssertionError(f"Unexpected URL {url}")

    monkeypatch.setattr(feed_discovery, "_safe_get", fake_safe_get)
    assert feed_discovery.is_youtube_channel_url("https://www.youtube.com/@fireship")
    assert not feed_discovery.is_youtube_channel_url("https://www.youtube.com/watch?v=dQw4w9WgXcQ")

    yt_found = feed_discovery.discover_feeds("https://www.youtube.com/@fireship")
    assert len(yt_found) == 1
    assert yt_found[0].kind == "youtube"
    assert yt_found[0].title == "Fireship Test"
    assert yt_found[0].week_counts[now.date().isoformat()] == 1

    blog_found = feed_discovery.discover_feeds("https://blog.example.com")
    assert len(blog_found) == 1
    assert blog_found[0].kind == "rss"
    assert blog_found[0].title == "Tech Signals"


def test_subscribe_imports_only_new_posts_and_tracks_7day_stats(client, monkeypatch):
    now = utcnow()
    yesterday = (now - timedelta(days=1)).isoformat()
    state = {
        "items": [
            ("old-1", "Yesterday Story", "https://techsignals.example.com/old", yesterday, "Old content " * 40),
        ]
    }

    monkeypatch.setattr(
        feed_discovery,
        "_safe_get",
        lambda url, **kw: ("https://techsignals.example.com/rss.xml", "application/rss+xml", _sample_rss_xml(state["items"])),
    )
    monkeypatch.setattr(
        article,
        "fetch_article",
        lambda url, **kw: article.ExtractedArticle(title="Fetched", text=("Full article paragraph with plenty of substantive words. " * 35)),
    )

    proj = client.post("/api/projects", json={"name": "Morning Tech"}).json()
    sub = client.post(
        "/api/rss/feeds",
        json={"url": "https://techsignals.example.com/rss.xml", "project_ids": [proj["id"]], "priority_weight": 3},
    )
    assert sub.status_code == 201
    feed = sub.json()
    assert feed["title"] == "Tech Signals"
    assert feed["project_ids"] == [proj["id"]]
    assert feed["post_count"] == 0  # 0 old posts imported!
    assert feed["week_total"] >= 1  # `i` info icon immediately sees 7-day XML rhythm!
    assert len(feed["daily_counts"]) == 7

    # Polling when nothing new arrived imports 0 posts
    p1 = client.post("/api/rss/feeds/poll").json()
    assert p1["new_posts"] == 0
    assert client.get("/api/rss/posts").json() == []

    # Now a brand-new post arrives after subscription
    future_ts = (utcnow() + timedelta(seconds=5)).isoformat()
    state["items"].insert(
        0,
        ("new-1", "Breaking AI Architecture", "https://techsignals.example.com/new-1", future_ts, "Short RSS teaser"),
    )
    p2 = client.post(f"/api/rss/feeds/{feed['id']}/poll")
    assert p2.status_code == 200
    assert p2.json()["new_posts"] == 1

    # Appears in "From my RSS" with full extracted text, and on-demand (not eagerly summarized!)
    stream = client.get("/api/rss/posts").json()
    assert len(stream) == 1
    assert stream[0]["title"] == "Breaking AI Architecture"
    assert stream[0]["analysis_status"] == "none"

    detail = client.get(f"/api/rss/posts/{stream[0]['id']}").json()
    assert "Full article paragraph" in detail["content_text"]

    # On-demand summarize works cleanly
    monkeypatch.setattr(
        gemini,
        "generate_document_sections",
        lambda req, prompts, pdf=None: [{"prompt_id": p.id, "title": p.title, "content": f"RSS summary {p.title}"} for p in prompts],
    )
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    summed = client.post(f"/api/rss/posts/{stream[0]['id']}/summarize")
    assert summed.status_code == 200
    assert summed.json()["analysis_status"] == "done"
    assert len(summed.json()["analysis"]["sections"]) >= 1


def test_admin_rss_policies_eager_and_retention_infinite(client, monkeypatch):
    # Admin reads default policies: eager_mode_allowed is False, owner retention is None (infinite)
    pol = client.get("/api/admin/rss-policies")
    assert pol.status_code == 200
    assert pol.json()["eager_mode_allowed"] is False
    assert pol.json()["retention_days"]["owner"] is None

    # Update retention for free users to 7 days and owner to infinite
    updated = client.put(
        "/api/admin/rss-policies",
        json={
            "eager_mode_allowed": True,
            "eager_plans": {"free": False, "admin": True, "owner": True},
            "retention_days": {"free": 7, "admin": 30, "owner": "infinite"},
            "auto_podcast_plans": {"free": True, "admin": True, "owner": True},
        },
    )
    assert updated.status_code == 200
    assert updated.json()["eager_mode_allowed"] is True
    assert updated.json()["retention_days"]["free"] == 7
    assert updated.json()["retention_days"]["owner"] is None

    # Verify non-admin free user has 7-day retention pruning applied while infinite keeps old posts
    free_headers = login(client, "reader@example.com")
    now = utcnow()
    monkeypatch.setattr(
        feed_discovery,
        "_safe_get",
        lambda url, **kw: ("https://r.example.com/rss.xml", "application/rss+xml", _sample_rss_xml([])),
    )
    f_res = client.post("/api/rss/feeds", json={"url": "https://r.example.com/rss.xml"}, headers=free_headers).json()
    free_me = client.get("/api/me", headers=free_headers).json()

    with SessionLocal() as db:
        db.add(
            RssPost(
                feed_id=f_res["id"],
                user_id=free_me["id"],
                guid="expired-guid",
                url="https://r.example.com/old",
                title="10 Days Old",
                published_at=now - timedelta(days=10),
                collected_at=now - timedelta(days=10),
                content_text="words " * 50,
                word_count=50,
            )
        )
        db.commit()

    client.post("/api/rss/feeds/poll", headers=free_headers)
    assert client.get("/api/rss/posts", headers=free_headers).json() == []


def test_scheduled_podcast_filters_short_posts_and_sends_overflow_message(client, monkeypatch):
    # Configure schedule with max_posts_per_episode=2 and min_post_words=50
    monkeypatch.setattr(podcast_worker, "submit", lambda pid: None)
    monkeypatch.setattr(feed_service.podcast_routes, "provider_missing", lambda prov: False)
    monkeypatch.setattr(feed_service.storage, "get_storage", lambda: object())

    monkeypatch.setattr(
        feed_discovery,
        "_safe_get",
        lambda url, **kw: ("https://news.example.com/rss.xml", "application/rss+xml", _sample_rss_xml([])),
    )
    proj = client.post("/api/projects", json={"name": "Daily AI"}).json()
    feed = client.post(
        "/api/rss/feeds",
        json={"url": "https://news.example.com/rss.xml", "project_ids": [proj["id"]], "priority_weight": 3},
    ).json()
    me = client.get("/api/me").json()

    now = utcnow()
    with SessionLocal() as db:
        # 1 tiny post (should be eliminated!) + 4 substantive posts (> max_posts_per_episode=2 -> triggers overflow message!)
        db.add(
            RssPost(
                feed_id=feed["id"],
                user_id=me["id"],
                guid="tiny-1",
                url="https://news.example.com/tiny",
                title="Tiny stub",
                published_at=now,
                collected_at=now,
                content_text="Too short.",
                word_count=2,
            )
        )
        for i in range(4):
            db.add(
                RssPost(
                    feed_id=feed["id"],
                    user_id=me["id"],
                    guid=f"story-{i}",
                    url=f"https://news.example.com/story-{i}",
                    title=f"Major Story {i}",
                    published_at=now + timedelta(seconds=i),
                    collected_at=now,
                    content_text=("Detailed substantive journalism content about technology. " * 30),
                    word_count=210,
                )
            )
        db.commit()

    sched = client.put(
        "/api/podcast-schedule",
        json={
            "enabled": True,
            "timezone": "Europe/Paris",
            "times": ["07:30", "18:30"],
            "grouping_mode": "global",
            "day_mode": "same_every_day",
            "active_days": [0, 1, 2, 3, 4, 5, 6],
            "project_ids": [proj["id"]],
            "max_posts_per_episode": 2,
            "min_post_words": 50,
            "priority_prompt": "Focus on deep architecture stories.",
        },
    )
    assert sched.status_code == 200
    assert sched.json()["timezone"] == "Europe/Paris"

    ran = client.post("/api/podcast-schedule/run-now")
    assert ran.status_code == 200
    assert len(ran.json()["created_podcast_ids"]) == 1

    # Verify unread overflow message was delivered to user's inbox!
    inbox = client.get("/api/messages").json()
    assert inbox["unread_count"] == 1
    msg = inbox["messages"][0]
    assert msg["kind"] == "rss_overflow"
    assert msg["action_target"] == "podcast_schedule"
    assert msg["meta"]["total_candidates"] == 4
    assert msg["meta"]["selected_count"] == 2

    # Mark read & delete
    client.post(f"/api/messages/{msg['id']}/read")
    assert client.get("/api/messages").json()["unread_count"] == 0
    assert client.delete(f"/api/messages/{msg['id']}").status_code == 204


def test_eleven_native_podcast_languages_and_schedule_language(client):
    from app import podcast_script, podcast_voice, tts

    expected = {"fr", "en-GB", "en", "it", "nl-BE", "pt", "es-ES", "es-LA", "de", "sv", "pl"}
    assert set(podcast_voice.LANGUAGES) == expected

    segments = [{"speaker": "A", "text": "Hello world."}, {"speaker": "B", "text": "Indeed."}]
    for lang in expected:
        names = podcast_script.speakers("two_hosts", lang)
        assert names["A"] and names["B"] and names["A"] != names["B"]

        fish_snap = podcast_voice.snapshot(podcast_voice.DEFAULTS, "fish", lang, "two_hosts", names)
        fish_req = tts.fish_body(segments, "two_hosts", lang, fish_snap)
        assert len(fish_req["language"]) == 2
        assert len(fish_req["reference_id"]) == 2
        assert all(len(vid) == 32 for vid in fish_req["reference_id"])

        google_snap = podcast_voice.snapshot(podcast_voice.DEFAULTS, "google", lang, "two_hosts", names)
        google_req = tts.gemini_request(segments, "two_hosts", lang, google_snap)
        speakers_cfg = google_req["generation_config"]["speech_config"]["speakers"]
        assert speakers_cfg[0]["language"] == podcast_voice.GOOGLE_LOCALES[lang]

    res = client.put("/api/podcast-schedule", json={"language": "nl-BE"})
    assert res.status_code == 200
    assert res.json()["language"] == "nl-BE"


def test_podcast_schedule_feed_selection_and_delete(client, monkeypatch):
    monkeypatch.setattr(podcast_worker, "submit", lambda pid: None)
    monkeypatch.setattr(feed_service.podcast_routes, "provider_missing", lambda prov: False)
    monkeypatch.setattr(feed_service.storage, "get_storage", lambda: object())
    monkeypatch.setattr(
        feed_discovery,
        "_safe_get",
        lambda url, **kw: (url, "application/rss+xml", _sample_rss_xml([])),
    )

    # Initially no schedule exists in DB
    initial = client.get("/api/podcast-schedule")
    assert initial.status_code == 200
    assert initial.json()["exists"] is False
    assert initial.json()["feed_ids"] == []

    # Subscribe two standalone feeds (no projects attached)
    f1 = client.post("/api/rss/feeds", json={"url": "https://a.example.com/rss.xml", "title": "Feed A"}).json()
    f2 = client.post("/api/rss/feeds", json={"url": "https://b.example.com/rss.xml", "title": "Feed B"}).json()
    me = client.get("/api/me").json()
    now = utcnow()
    with SessionLocal() as db:
        db.add(
            RssPost(
                feed_id=f1["id"], user_id=me["id"], guid="a-1", url="https://a.example.com/1",
                title="Story From A", published_at=now, collected_at=now,
                content_text="Substantive article content from feed A. " * 25, word_count=150,
            )
        )
        db.add(
            RssPost(
                feed_id=f2["id"], user_id=me["id"], guid="b-1", url="https://b.example.com/1",
                title="Story From B", published_at=now, collected_at=now,
                content_text="Substantive article content from feed B. " * 25, word_count=150,
            )
        )
        db.commit()

    # Save schedule selecting ONLY Feed B (plus an invalid non-owned feed id that must be ignored)
    saved = client.put(
        "/api/podcast-schedule",
        json={"enabled": True, "timezone": "Europe/Paris", "feed_ids": [f2["id"], 999999]},
    )
    assert saved.status_code == 200
    assert saved.json()["exists"] is True
    assert saved.json()["feed_ids"] == [f2["id"]]

    # Running uses only Feed B, leaving Feed A's post untouched
    ran = client.post("/api/podcast-schedule/run-now")
    assert ran.status_code == 200
    assert len(ran.json()["created_podcast_ids"]) == 1
    with SessionLocal() as db:
        p_a = db.query(RssPost).filter_by(guid="a-1").one()
        p_b = db.query(RssPost).filter_by(guid="b-1").one()
        assert p_a.podcasted_at is None
        assert p_b.podcasted_at is not None

    # Delete removes the schedule row completely
    deleted = client.delete("/api/podcast-schedule")
    assert deleted.status_code == 204
    after = client.get("/api/podcast-schedule")
    assert after.status_code == 200
    assert after.json()["exists"] is False


def test_multiple_named_schedules_independent_tracking_and_titles(client, monkeypatch):
    from app.models import Podcast

    submitted = []
    monkeypatch.setattr(podcast_worker, "submit", lambda pid: submitted.append(pid))
    monkeypatch.setattr(feed_service.podcast_routes, "provider_missing", lambda prov: False)
    monkeypatch.setattr(feed_service.storage, "get_storage", lambda: object())
    monkeypatch.setattr(
        feed_discovery,
        "_safe_get",
        lambda url, **kw: (url, "application/rss+xml", _sample_rss_xml([])),
    )

    f_news = client.post("/api/rss/feeds", json={"url": "https://news.example.com/rss.xml", "title": "World News"}).json()
    f_ai = client.post("/api/rss/feeds", json={"url": "https://ai.example.com/rss.xml", "title": "YouTube IA"}).json()
    me = client.get("/api/me").json()
    now = utcnow()
    with SessionLocal() as db:
        db.add(
            RssPost(
                feed_id=f_news["id"], user_id=me["id"], guid="n-1", url="https://news.example.com/1",
                title="Morning Headline", published_at=now, collected_at=now,
                content_text="Detailed journalism content about world events. " * 25, word_count=150,
            )
        )
        db.add(
            RssPost(
                feed_id=f_ai["id"], user_id=me["id"], guid="ai-1", url="https://ai.example.com/1",
                title="AI Deep Dive", published_at=now, collected_at=now,
                content_text="Deep dive into transformer architectures and agents. " * 25, word_count=150,
            )
        )
        db.commit()

    # Create two independent named schedules (one uses ONLY news, one uses BOTH feeds to verify per-schedule tracking)
    s1 = client.post(
        "/api/podcast-schedules",
        json={"name": "News", "enabled": True, "times": ["07:30"], "feed_ids": [f_news["id"]]},
    )
    assert s1.status_code == 201
    s2 = client.post(
        "/api/podcast-schedules",
        json={"name": "YouTube IA", "enabled": True, "times": ["19:00"], "feed_ids": [f_news["id"], f_ai["id"]]},
    )
    assert s2.status_code == 201

    listed = client.get("/api/podcast-schedules").json()
    assert [s["name"] for s in listed] == ["News", "YouTube IA"]

    # Run BOTH back-to-back: both must enqueue even while the first is still queued, AND s2 must STILL pick up n-1!
    r1 = client.post(f"/api/podcast-schedules/{s1.json()['id']}/run-now").json()
    r2 = client.post(f"/api/podcast-schedules/{s2.json()['id']}/run-now").json()
    assert len(r1["created_podcast_ids"]) == 1
    assert len(r2["created_podcast_ids"]) == 1
    assert len(submitted) == 2

    with SessionLocal() as db:
        p1 = db.get(Podcast, r1["created_podcast_ids"][0])
        p2 = db.get(Podcast, r2["created_podcast_ids"][0])
        assert p1.title.startswith("News — ")
        assert p2.title.startswith("YouTube IA — ")
        assert len(p1.sources) == 1
        assert len(p2.sources) == 2  # Independent tracking: n-1 was NOT excluded from YouTube IA!

    # Updating and deleting one schedule does not affect the other
    upd = client.put(f"/api/podcast-schedules/{s1.json()['id']}", json={"name": "Morning News"})
    assert upd.status_code == 200
    assert upd.json()["name"] == "Morning News"
    assert client.delete(f"/api/podcast-schedules/{s1.json()['id']}").status_code == 204
    remaining = client.get("/api/podcast-schedules").json()
    assert [s["name"] for s in remaining] == ["YouTube IA"]


def test_youtube_data_api_discovery_polling_and_rss_fallback(client, monkeypatch):
    import httpx
    from app import youtube_data_api

    youtube_data_api.reset_caches()
    cid = "UCsBjURrPoezykLs9EqgamOA"
    uploads = "UUsBjURrPoezykLs9EqgamOA"
    now = utcnow()
    later = now + timedelta(minutes=10)
    calls = []

    monkeypatch.setenv("YOUTUBE_DATA_API_KEY", "test-yt-key")

    state = {
        "quota_error": False,
        "playlist_items": [
            {
                "snippet": {
                    "title": "Old Video",
                    "description": "Initial video description.",
                    "publishedAt": (now - timedelta(days=1)).isoformat().replace("+00:00", "Z"),
                    "resourceId": {"videoId": "oldvid00001"},
                },
                "contentDetails": {
                    "videoId": "oldvid00001",
                    "videoPublishedAt": (now - timedelta(days=1)).isoformat().replace("+00:00", "Z"),
                },
            }
        ],
        "videos": {
            "oldvid00001": "none",
            "newvid00002": "none",
            "livevid0003": "upcoming",
        },
    }

    def fake_api_get(endpoint, params, client=None):
        calls.append((endpoint, dict(params)))
        if state["quota_error"]:
            resp = httpx.Response(
                403,
                json={"error": {"errors": [{"reason": "quotaExceeded"}]}},
            )
            if youtube_data_api._is_quota_error(resp):
                youtube_data_api._trip_quota_cooldown()
            return None
        if endpoint == "channels":
            return {
                "items": [
                    {
                        "id": cid,
                        "snippet": {"title": "Fireship API"},
                        "contentDetails": {"relatedPlaylists": {"uploads": uploads}},
                    }
                ]
            }
        if endpoint == "playlistItems":
            return {"items": state["playlist_items"]}
        if endpoint == "videos":
            ids = [v for v in params.get("id", "").split(",") if v]
            return {
                "items": [
                    {"id": vid, "snippet": {"liveBroadcastContent": state["videos"].get(vid, "none")}}
                    for vid in ids
                ]
            }
        return None

    monkeypatch.setattr(youtube_data_api, "_api_get", fake_api_get)

    # Bare @handle is recognized and resolved via YouTube Data API v3 (channels.list + playlistItems.list)
    assert feed_discovery.is_youtube_channel_url("@fireship")
    sub = client.post("/api/rss/feeds", json={"url": "@fireship"})
    assert sub.status_code == 201
    feed = sub.json()
    assert feed["title"] == "Fireship API"
    assert feed["kind"] == "youtube"
    assert feed["feed_url"] == f"https://www.youtube.com/feeds/videos.xml?channel_id={cid}"
    assert feed["post_count"] == 0  # watermark keeps old video out

    # New normal video + upcoming live stream arrive; upcoming live must be skipped
    state["playlist_items"] = [
        {
            "snippet": {
                "title": "Upcoming Live",
                "description": "Starts tomorrow",
                "publishedAt": later.isoformat().replace("+00:00", "Z"),
                "resourceId": {"videoId": "livevid0003"},
            },
            "contentDetails": {"videoId": "livevid0003", "videoPublishedAt": later.isoformat().replace("+00:00", "Z")},
        },
        {
            "snippet": {
                "title": "Brand New Drop",
                "description": "Deep dive via API",
                "publishedAt": later.isoformat().replace("+00:00", "Z"),
                "resourceId": {"videoId": "newvid00002"},
            },
            "contentDetails": {"videoId": "newvid00002", "videoPublishedAt": later.isoformat().replace("+00:00", "Z")},
        },
    ] + state["playlist_items"]

    polled = client.post(f"/api/rss/feeds/{feed['id']}/poll").json()
    assert polled["new_posts"] == 1
    posts = client.get("/api/rss/posts").json()
    assert [p["title"] for p in posts] == ["Brand New Drop"]
    assert posts[0]["video_id"] == "newvid00002"
    # channels.list was only called once (cached); never called search.list
    assert sum(1 for ep, _ in calls if ep == "channels") == 1
    assert not any(ep == "search" for ep, _ in calls)

    # Quota exceeded -> seamless fallback to RSS XML without failing the poll
    state["quota_error"] = True
    fallback_vid = "fallback004"
    fallback_xml = _sample_yt_atom_xml(
        cid,
        [
            (fallback_vid, "RSS Fallback Video", (later + timedelta(minutes=5)).isoformat()),
        ],
    )
    monkeypatch.setattr(
        feed_discovery,
        "_safe_get",
        lambda url, **kw: (f"https://www.youtube.com/feeds/videos.xml?channel_id={cid}", "application/atom+xml", fallback_xml),
    )

    polled_fb = client.post(f"/api/rss/feeds/{feed['id']}/poll").json()
    assert polled_fb["new_posts"] == 1
    posts_after = client.get("/api/rss/posts").json()
    assert any(p["video_id"] == fallback_vid and p["title"] == "RSS Fallback Video" for p in posts_after)
    assert polled_fb["feed"]["last_error"] is None

    youtube_data_api.reset_caches()

