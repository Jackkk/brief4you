---
trigger: always_on
---

# Post-Change Workflow (Brief4you)

After making any code change in `brief4you/`, **activate and follow** the `post-change-workflow` skill at `.agents/skills/post-change-workflow/SKILL.md`:

1. Update the owning doc(s) in `docs/` in place (no dated changelogs).
2. Run `.venv/bin/python -m pytest` when backend/API code changes.
3. Run `npm run build` in `web/` when web code changes.
4. Run `.agents/skills/post-change-workflow/scripts/rebuild-extension-zip.sh` when `web/extension/**` or shared modules imported by the extension change.
5. Check SSE live-sync compliance, Swift 6 / `Localizable.xcstrings` hygiene for iOS, and `git status --short`.
6. **Git commit & push:** Authorized whenever the user explicitly asks to commit/push (do not auto-commit/push unasked).
