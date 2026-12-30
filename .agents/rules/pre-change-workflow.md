---
trigger: always_on
---

# Pre-Change Workflow (Brief4you)

Before making any code change in `brief4you/`, **activate and follow** the `pre-change-workflow` skill at `.agents/skills/pre-change-workflow/SKILL.md`:

1. Default to **optimistic selection and mutations** (0ms local feedback, merge returned record on success, per-item rollback + non-blocking Retry toast on error).
2. Design for **performance** (reuse ETag/analysis/in-memory caches, avoid N+1 queries and polling, keep refreshes silent, protect Render free-tier cold starts & sleep guards).
3. Check the owning doc and reuse shared modules before creating new code (noting shared `web/src/` files imported by the Chrome Extension).
4. Plan affected clients, SSE live-sync domains, owner-scoping/`DELETE /api/me` cascades, and paid-API cost guardrails upfront.
5. Plan `en`/`fr` UI text changes (with Admin Texts/DB sync) and reuse design tokens and accessible tooltips.
