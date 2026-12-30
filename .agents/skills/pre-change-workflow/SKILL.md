---
name: pre-change-workflow
description: >-
  Run Brief4you's pre-change design and planning checklist before modifying code
  in brief4you/: default to optimistic selection/mutations with rollback, design
  for performance and Render free-tier constraints, reuse existing caches/tokens/helpers,
  and plan cross-client SSE, privacy, cost, and UI text impact up front. Use before
  every code change in brief4you/.
---

# Brief4you Pre-Change Workflow

Review these checks **before** editing code in `brief4you/`. Keep the plan lightweight for small edits — only call out the items that apply to the change.

## 1. Optimistic Selection & Mutations (0ms UI Feedback)

Follow [`docs/design.md`](../../../docs/design.md) for any user interaction that changes state or selection:
- Apply selection changes, toggles, renames, deletes, project assignments, and podcast queue updates **optimistically at 0ms**.
- On API success, merge **only the returned record** into local state rather than triggering a full-list reload.
- On API failure, perform a **per-item rollback** and show a **non-blocking Retry toast** (never discard user input or reset unrelated search/scroll/modal state).

## 2. Performance First

- **Minimize round-trips & payloads:** Batch requests where practical, avoid N+1 SQLAlchemy queries, and return compact payloads.
- **Reuse caches before fetching:** Leverage `ETag` / `304 Not Modified` (e.g. `/api/texts`), in-memory caches, and shared analysis caches (`video_analyses`, article `url_hash`, `document_analyses`). Never add redundant polling intervals when SSE already covers the domain.
- **Keep UI responsive:** Avoid blocking spinners for background refreshes (`silent` reloads), debounce rapid inputs, and avoid unnecessary re-renders or full-page remounts.
- **Respect Render free-tier & mobile constraints:** Use calm waiting states for cold starts, close SSE streams when hidden or idle, never hold a DB session open during streaming, and keep mobile/extension memory and battery usage lean.

## 3. Reuse Before Creating (Minimal Scope)

- Check the owning doc in `docs/` (`product.md`, `architecture.md`, `database.md`, `design.md`, `design-tokens.json`) before designing new behavior or routes.
- Reuse existing shared modules (`backend/app/*_service.py`, `web/src/`, `ios/Shared/`) across Web, Chrome Extension, and iOS instead of duplicating logic.
- Note upfront if a `web/src/` module you plan to edit is imported by the Chrome Extension (will trigger an extension zip rebuild after the change).

## 4. Plan Cross-Client Sync, Privacy & Cost

- **Affected clients:** Identify which units need updates (Backend, Web, Chrome Extension, iOS App, Share Extension, future Android).
- **SSE live sync:** If mutating user-visible data, plan the `events.notify(user_id, *domains)` / `events.notify_all(...)` call and silent client handlers upfront (per `sse-live-sync.md`).
- **Ownership & deletion safety:** Verify user-owned records stay owner-scoped, private PDFs never leak into shared caches, and new tables cascade cleanly on `DELETE /api/me`.
- **Paid-provider cost guardrails:** Avoid unnecessary calls to TranscriptAPI, Gemini, or TTS when a cached transcript/analysis or on-demand translation (`POST /api/links/{id}/translate`) can be reused.

## 5. UI Texts, Tokens & Accessibility

- **Copy & localization:** Plan any created, updated, or deleted text elements in both `en` and `fr` (preserving exact placeholders) so they stay synced with `ui_texts_seed.json`, the DB, and Admin Texts (`TextsAdminPage.tsx`).
- **Design tokens & states:** Reuse tokens from `docs/design-tokens.json` (`styles.css`, `ext.css`, `Theme.swift`) for light/dark contrast, accessible `[data-tip]` tooltips, keyboard focus, and empty/error states.

## 6. Keep Rules & Skills Aligned

- If a planned change alters a project convention or workflow (e.g., how texts, caches, builds, or SSE work), plan the corresponding update to `pre-change-workflow`, `post-change-workflow`, and `.agents/rules/`.
