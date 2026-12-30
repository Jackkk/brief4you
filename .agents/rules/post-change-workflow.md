---
trigger: always_on
---

# Post-Change Workflow (Brief4you)

After making any code change in `brief4you/`, **activate and follow** the `post-change-workflow` skill at `.agents/skills/post-change-workflow/SKILL.md`:

1. Update the owning doc(s) in `docs/` in place (no dated changelogs).
2. If any UI text is created, updated, or deleted, sync `backend/app/data/ui_texts_seed.json`, the backing `ui_texts` / `ui_text_history` / `ui_texts_version` DB layer, and the Admin Texts editor (`TextsAdminPage.tsx` / `text_service.py` / `text_routes.py`), invalidating cache and bumping version/SSE as needed.
3. Run `.venv/bin/python -m pytest` when backend/API code changes.
4. Run `npm run build` in `web/` when web code changes.
5. Run `.agents/skills/post-change-workflow/scripts/rebuild-extension-zip.sh` when `web/extension/**` or shared modules imported by the extension change.
6. Check SSE live-sync compliance, Swift 6 / `Localizable.xcstrings` hygiene for iOS, and `git status --short`.
7. If project rules or workflows change (e.g., how UI texts, builds, or tests are managed), update the skill and paired rules to stay in sync.
8. **Git commit & push:** Authorized whenever the user explicitly asks to commit/push (do not auto-commit/push unasked).
