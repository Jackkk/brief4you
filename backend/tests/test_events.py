"""Tests for the SSE live-sync hub and `/api/events` endpoint."""
import asyncio
import json
import threading

from app import events
from tests.conftest import ANON


def test_events_requires_auth(client):
    res = client.get("/api/events", headers=ANON)
    assert res.status_code == 401


def test_events_rejects_bad_token(client):
    res = client.get("/api/events", headers={"Authorization": "Bearer lk_invalid"})
    assert res.status_code == 401


def test_subscribe_receives_cross_thread_notify_and_isolates_users():
    async def run():
        gen_a = events.subscribe(101)
        gen_b = events.subscribe(202)
        try:
            first_a = await anext(gen_a)
            first_b = await anext(gen_b)
            assert first_a.startswith("event: connected\n")
            assert first_b.startswith("event: connected\n")

            # Notify user 101 from a separate thread (like FastAPI sync routes / workers)
            t = threading.Thread(target=events.notify, args=(101, "projects", "links", "links", "ignored"))
            t.start()
            t.join()

            frame_a = await asyncio.wait_for(anext(gen_a), timeout=2.0)
            assert frame_a.startswith("event: change\n")
            data_line = [ln for ln in frame_a.splitlines() if ln.startswith("data: ")][0]
            payload = json.loads(data_line[len("data: "):])
            assert payload == {"domains": ["links", "projects"]}

            # User 202 must NOT receive user 101's event
            try:
                await asyncio.wait_for(anext(gen_b), timeout=0.15)
                assert False, "User 202 unexpectedly received user 101's event"
            except asyncio.TimeoutError:
                pass
        finally:
            await gen_a.aclose()
            await gen_b.aclose()

    asyncio.run(run())


def test_mutation_emits_sse_event(client, monkeypatch):
    seen = []
    monkeypatch.setattr(events, "notify", lambda uid, *domains: seen.append((uid, sorted(set(domains)))))

    res = client.post("/api/projects", json={"name": "SSE Project"})
    assert res.status_code == 201
    assert any("projects" in domains for _uid, domains in seen)
