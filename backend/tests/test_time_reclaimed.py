"""Tests for canonical Time Reclaimed stats, especially RSS-generated podcasts."""

from app import article, stats_routes
from app.database import SessionLocal
from app.models import Link, Podcast, RssFeed, RssPost, STANDARD, User, VideoMeta, WebAnalysis, WebArticle


def test_rss_podcast_uses_cleaned_word_count_and_avoids_link_id_collision(client):
    stats_routes.clear_stats_cache()
    with SessionLocal() as db:
        user = db.query(User).filter(User.email == "jack.roubaud@gmail.com").one()

        # Library web link with id=L (analysed, cleaned word_count=1100 => 300s read time).
        web_url = "https://example.com/library-article"
        uhash = article.url_hash(web_url)
        link = Link(
            user_id=user.id,
            url=web_url,
            title="Library Article",
            kind="web",
            language="en",
        )
        db.add(link)
        db.add(WebArticle(url_hash=uhash, url=web_url, title="Library Article", text="word " * 1100, word_count=1100))
        db.add(
            WebAnalysis(
                url_hash=uhash,
                language="en",
                prompt_set=STANDARD,
                status="done",
                model="test-model",
                sections=[{"title": "Summary", "content": "word " * 220}],  # 60s brief read
            )
        )
        db.flush()

        # RSS feed & posts: first post intentionally gets its id set to collide with link.id.
        feed = RssFeed(
            user_id=user.id,
            feed_url="https://example.com/rss.xml",
            title="Example Feed",
            kind="rss",
        )
        db.add(feed)
        db.flush()

        used_post = RssPost(
            id=link.id,  # intentional ID collision with Link.id
            feed_id=feed.id,
            user_id=user.id,
            guid="g-used",
            url="https://example.com/rss-used-post",
            title="Used RSS Post",
            word_count=2200,  # 600s cleaned reading time
            content_text="clean " * 2200,
        )
        unused_post = RssPost(
            feed_id=feed.id,
            user_id=user.id,
            guid="g-unused",
            url="https://example.com/rss-unused-post",
            title="Unused RSS Post",
            word_count=4400,  # would be 1200s if wrongly included
            content_text="unused " * 4400,
        )
        yt_post = RssPost(
            feed_id=feed.id,
            user_id=user.id,
            guid="g-yt",
            url="https://www.youtube.com/watch?v=rssvid12345",
            title="RSS Video",
            video_id="rssvid12345",
            word_count=0,
        )
        db.add_all([used_post, unused_post, yt_post])
        db.add(VideoMeta(video_id="rssvid12345", length_seconds=900))  # 15m video
        db.flush()

        podcast = Podcast(
            user_id=user.id,
            project_name="Morning RSS",
            title="Briefing – Morning RSS",
            provider="google",
            model="tts-test",
            script_model="script-test",
            style="two_hosts",
            duration_minutes=5,
            language="en",
            status="done",
            stage="done",
            audio_duration=300.0,  # 5m podcast
            storage_prefix="podcasts/test-rss-reclaim",
            sources=[
                {
                    "link_id": used_post.id,
                    "source_kind": "rss",
                    "rss_post_id": used_post.id,
                    "title": "[Example Feed] Used RSS Post",
                    "url": used_post.url,
                    "type": "pdf",
                    "used": ["document_text"],
                    "truncated": False,
                    "word_count": used_post.word_count,
                },
                {
                    "link_id": unused_post.id,
                    "source_kind": "rss",
                    "rss_post_id": unused_post.id,
                    "title": "[Example Feed] Unused RSS Post",
                    "url": unused_post.url,
                    "type": "pdf",
                    "used": [],  # NOT used in script
                    "truncated": False,
                    "word_count": unused_post.word_count,
                },
                {
                    "link_id": yt_post.id,
                    "source_kind": "rss",
                    "rss_post_id": yt_post.id,
                    "title": "[Example Feed] RSS Video",
                    "url": yt_post.url,
                    "video_id": yt_post.video_id,
                    "type": "video",
                    "used": ["transcript"],
                    "truncated": False,
                },
            ],
        )
        db.add(podcast)
        db.commit()

    resp = client.get("/api/stats/time-reclaimed")
    assert resp.status_code == 200
    data = resp.json()["all"]

    # Library brief: 1100 words / 220 WPM = 300s original; 220 words / 220 WPM = 60s brief => 240s saved.
    assert data["brief_count"] == 1
    assert data["brief_original_seconds"] == 300
    assert data["brief_read_seconds"] == 60
    assert data["brief_saved_seconds"] == 240

    # RSS podcast: used_post (600s) + yt_post (900s) = 1500s; unused_post excluded.
    # Audio = 300s => 1200s saved.
    assert data["podcast_count"] == 1
    assert data["podcast_source_seconds"] == 1500
    assert data["podcast_audio_seconds"] == 300
    assert data["podcast_saved_seconds"] == 1200

    # Total MUST include both the non-colliding library brief (240s) and the RSS podcast (1200s).
    assert data["total_saved_seconds"] == 1440


def test_legacy_rss_podcast_without_source_kind_resolves_by_url(client):
    stats_routes.clear_stats_cache()
    with SessionLocal() as db:
        user = db.query(User).filter(User.email == "jack.roubaud@gmail.com").one()
        link = Link(
            user_id=user.id,
            url="https://example.com/unrelated-video",
            title="Unrelated Video",
            video_id="unrel123456",
            kind="youtube",
            language="en",
        )
        db.add(link)
        db.add(VideoMeta(video_id="unrel123456", length_seconds=3600))  # 1h unrelated video
        feed = RssFeed(
            user_id=user.id,
            feed_url="https://example.com/legacy.xml",
            title="Legacy Feed",
            kind="rss",
        )
        db.add(feed)
        db.flush()
        post = RssPost(
            feed_id=feed.id,
            user_id=user.id,
            guid="g-legacy",
            url="https://example.com/legacy-rss-article",
            title="Legacy RSS Article",
            word_count=880,  # 240s cleaned read time
            content_text="word " * 880,
        )
        db.add(post)
        db.flush()

        # Legacy snapshot: no source_kind / rss_post_id, and link_id collides with `link.id`.
        podcast = Podcast(
            user_id=user.id,
            project_name="Legacy RSS",
            title="Briefing – Legacy RSS",
            provider="google",
            model="tts-test",
            script_model="script-test",
            style="two_hosts",
            duration_minutes=2,
            language="en",
            status="done",
            stage="done",
            audio_duration=120.0,
            storage_prefix="podcasts/test-legacy-rss",
            sources=[
                {
                    "link_id": link.id,
                    "title": "[Legacy Feed] Legacy RSS Article",
                    "url": post.url,
                    "type": "pdf",
                    "used": ["document_text"],
                    "truncated": False,
                }
            ],
        )
        db.add(podcast)
        db.commit()

    resp = client.get("/api/stats/time-reclaimed")
    assert resp.status_code == 200
    data = resp.json()["all"]
    assert data["podcast_count"] == 1
    assert data["podcast_source_seconds"] == 240  # NOT 3600 from colliding Link!
    assert data["podcast_saved_seconds"] == 120
