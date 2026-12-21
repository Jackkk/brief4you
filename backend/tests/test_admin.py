"""Tests for roles (owner / admin / user), owner settings (cost visibility & pricing), and usage dashboard."""
from app.database import SessionLocal
from app.models import Document, Link, User
from .conftest import login

YT = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"


def test_owner_admin_user_roles_and_permissions(client):
    # Fixture user is jack.roubaud@gmail.com -> owner
    me = client.get("/api/me").json()
    assert me["role"] == "owner" and me["is_owner"] is True and me["is_admin"] is True and me["can_see_costs"] is True

    # Regular user cannot access admin or owner endpoints
    alice = login(client, "alice@example.com")
    assert client.get("/api/admin/dashboard", headers=alice).status_code == 403
    assert client.get("/api/admin/users", headers=alice).status_code == 403
    assert client.get("/api/admin/owner-settings", headers=alice).status_code == 403

    # Owner lists users and promotes Alice to admin
    users = client.get("/api/admin/users").json()
    alice_row = next(u for u in users if u["email"] == "alice@example.com")
    owner_row = next(u for u in users if u["role"] == "owner")
    assert alice_row["role"] == "user"

    # Cannot demote owner
    assert client.patch(f"/api/admin/users/{owner_row['id']}/role", json={"role": "user"}).status_code == 400

    promoted = client.patch(f"/api/admin/users/{alice_row['id']}/role", json={"role": "admin"})
    assert promoted.status_code == 200 and promoted.json()["role"] == "admin"

    # Alice is now admin: can view dashboard & users, cannot access owner settings or change roles
    alice_me = client.get("/api/me", headers=alice).json()
    assert alice_me["role"] == "admin" and alice_me["is_admin"] is True and alice_me["is_owner"] is False
    assert alice_me["can_see_costs"] is False
    assert client.get("/api/admin/users", headers=alice).status_code == 200
    assert client.get("/api/admin/owner-settings", headers=alice).status_code == 403
    assert client.patch(f"/api/admin/users/{alice_row['id']}/role", json={"role": "user"}, headers=alice).status_code == 403

    # Owner demotes Alice back to user
    demoted = client.patch(f"/api/admin/users/{alice_row['id']}/role", json={"role": "user"})
    assert demoted.status_code == 200 and demoted.json()["role"] == "user"
    assert client.get("/api/admin/dashboard", headers=alice).status_code == 403


def test_admin_cost_visibility_toggle_and_pricing_overrides(client, fake_ai):
    alice = login(client, "alice@example.com")
    alice_id = client.get("/api/me", headers=alice).json()["id"]
    assert client.patch(f"/api/admin/users/{alice_id}/role", json={"role": "admin"}).status_code == 200

    # Generate one video analysis + one cache hit
    assert client.post("/api/links", json={"url": YT}).status_code == 201
    assert client.post("/api/links", json={"url": YT}, headers=alice).status_code == 201

    # By default, admin cannot see costs in $
    admin_dash = client.get("/api/admin/dashboard?period=month", headers=alice).json()
    assert admin_dash["can_see_costs"] is False
    assert admin_dash["totals"]["videos"] == 2
    assert admin_dash["totals"]["cache_hits"] == 1
    assert "total_cost_usd" not in admin_dash["totals"]
    assert admin_dash["top_users"] is None

    # Owner sees costs + top users
    owner_dash = client.get("/api/admin/dashboard?period=month").json()
    assert owner_dash["can_see_costs"] is True
    assert "total_cost_usd" in owner_dash["totals"]
    assert owner_dash["top_users"] is not None
    assert owner_dash["includes_s3_cost"] is True

    # Owner enables cost visibility for admins and updates TranscriptAPI + S3 pricing
    updated = client.put("/api/admin/owner-settings", json={
        "admin_can_see_costs": True,
        "pricing": {"transcript_api_per_credit": 0.02, "s3_gb_month": 0.05},
    })
    assert updated.status_code == 200
    body = updated.json()
    assert body["admin_can_see_costs"] is True
    assert body["pricing"]["transcript_api_per_credit"] == 0.02
    assert body["pricing"]["s3_gb_month"] == 0.05

    # Now Alice sees costs in $ (still no top_users)
    admin_dash_after = client.get("/api/admin/dashboard?period=month", headers=alice).json()
    assert admin_dash_after["can_see_costs"] is True
    assert "total_cost_usd" in admin_dash_after["totals"]
    assert admin_dash_after["top_users"] is None

    # Reset pricing restores defaults
    reset = client.put("/api/admin/owner-settings", json={"reset_pricing": True})
    assert reset.status_code == 200
    assert reset.json()["pricing"] == reset.json()["default_pricing"]


def test_dashboard_periods_and_monthly_s3_storage_cost(client):
    # Insert a 1 GiB document record directly to verify monthly S3 cost calculation
    owner_id = client.get("/api/me").json()["id"]
    with SessionLocal() as db:
        link = Link(user_id=owner_id, url="https://example.com/big.pdf", title="Big PDF", kind="pdf")
        db.add(link)
        db.flush()
        db.add(Document(
            link_id=link.id, user_id=owner_id, filename="big.pdf", storage_key="docs/1/big.pdf",
            size_bytes=1024 ** 3, sha256="a" * 64, page_count=10, pages_read=10, pages_without_text=0,
            text="hello", text_chars=5, text_truncated=False,
        ))
        db.commit()

    # Day view: does not include S3 monthly storage row in by_provider
    day_dash = client.get("/api/admin/dashboard?period=day").json()
    assert day_dash["includes_s3_cost"] is False
    assert len(day_dash["series"]) == 14
    assert all(p["provider"] != "s3_storage" for p in day_dash["by_provider"])

    # Week view: 12 buckets
    week_dash = client.get("/api/admin/dashboard?period=week").json()
    assert len(week_dash["series"]) == 12

    # Month view: 12 buckets, includes S3 cost (~$0.015 for 1 GiB at default rate)
    month_dash = client.get("/api/admin/dashboard?period=month").json()
    assert month_dash["includes_s3_cost"] is True
    assert len(month_dash["series"]) == 12
    assert month_dash["totals"]["storage_gb"] == 1.0
    assert month_dash["totals"]["storage_monthly_cost_usd"] == 0.015
    s3_row = next(p for p in month_dash["by_provider"] if p["provider"] == "s3_storage")
    assert s3_row["cost_usd"] == 0.015

    # Year view: 5 buckets
    year_dash = client.get("/api/admin/dashboard?period=year").json()
    assert len(year_dash["series"]) == 5
    assert year_dash["includes_s3_cost"] is True
