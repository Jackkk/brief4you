"""Tests for Admin runtime configuration overrides (`app_meta` key `admin_runtime_config`)."""


def test_runtime_config_get_save_and_reset(client):
    res = client.get("/api/admin/config")
    assert res.status_code == 200
    body = res.json()
    assert "effective" in body and "overrides" in body and "defaults" in body
    assert body["overrides"] == {}
    default_limit = body["defaults"]["daily_analysis_limit"]

    # Override a few settings
    upd = client.put(
        "/api/admin/config",
        json={
            "values": {
                "daily_analysis_limit": 50,
                "podcast_monthly_budget_usd": 125.5,
                "gemini_model": "gemini-2.5-pro",
                "pdf_max_mb": 35,
            }
        },
    )
    assert upd.status_code == 200
    saved = upd.json()
    assert saved["effective"]["daily_analysis_limit"] == 50
    assert saved["effective"]["podcast_monthly_budget_usd"] == 125.5
    assert saved["effective"]["gemini_model"] == "gemini-2.5-pro"
    assert saved["effective"]["pdf_max_mb"] == 35
    assert saved["defaults"]["daily_analysis_limit"] == default_limit

    # Clear one override by passing None
    cleared = client.put("/api/admin/config", json={"values": {"daily_analysis_limit": None}})
    assert cleared.status_code == 200
    assert "daily_analysis_limit" not in cleared.json()["overrides"]
    assert cleared.json()["effective"]["daily_analysis_limit"] == default_limit

    # Reset all overrides
    reset = client.put("/api/admin/config", json={"reset": True})
    assert reset.status_code == 200
    assert reset.json()["overrides"] == {}
    assert reset.json()["effective"] == reset.json()["defaults"]
