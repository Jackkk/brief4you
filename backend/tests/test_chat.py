"""Tests for per-document chat API and admin per-plan chat model configuration."""
from app import chat_routes


def test_chat_models_admin_config_and_document_chat_lifecycle(client, monkeypatch):
    # Default chat models exist for all 3 plans
    cfg = client.get("/api/admin/chat-models")
    assert cfg.status_code == 200
    body = cfg.json()
    assert set(body["models"].keys()) == {"free", "admin", "owner"}

    # Admin updates per-plan chat models
    upd = client.put(
        "/api/admin/chat-models",
        json={"free": "gemini-2.5-flash-lite", "admin": "gemini-2.5-flash", "owner": "gemini-2.5-pro"},
    )
    assert upd.status_code == 200
    assert upd.json()["models"]["free"] == "gemini-2.5-flash-lite"
    assert upd.json()["models"]["owner"] == "gemini-2.5-pro"

    # Create a saved link (no paid calls: fake transcript/analysis avoided by saving a web URL directly)
    link = client.post("/api/links", json={"url": "https://example.com/article", "title": "Test Article"})
    assert link.status_code == 201
    link_id = link.json()["id"]

    # Initially empty chat
    empty = client.get(f"/api/links/{link_id}/chat")
    assert empty.status_code == 200
    assert empty.json()["messages"] == []
    called_models = []

    def fake_reply(model, context, history, user_message, language="en"):
        called_models.append((model, len(history), user_message))
        return f"Answer about: {user_message}", 120, 40

    monkeypatch.setattr(chat_routes, "generate_chat_reply", fake_reply)

    # First turn
    r1 = client.post(f"/api/links/{link_id}/chat", json={"message": "What is the main point?"})
    assert r1.status_code == 200
    data1 = r1.json()
    assert len(data1["messages"]) == 2
    assert data1["messages"][0]["role"] == "user"
    assert data1["messages"][1]["role"] == "assistant"
    assert "What is the main point?" in data1["messages"][1]["content"]
    assert data1["assistant_message"]["model"] == data1["model"]

    # Second turn sees history
    r2 = client.post(f"/api/links/{link_id}/chat", json={"message": "Give 2 takeaways."})
    assert r2.status_code == 200
    assert len(r2.json()["messages"]) == 4
    assert called_models[1][1] == 2

    # Persisted on GET
    hist = client.get(f"/api/links/{link_id}/chat")
    assert hist.status_code == 200
    assert len(hist.json()["messages"]) == 4

    # Delete clears stored discussion
    deleted = client.delete(f"/api/links/{link_id}/chat")
    assert deleted.status_code == 204
    assert client.get(f"/api/links/{link_id}/chat").json()["messages"] == []
