---
trigger: always_on
---

# Brief4you Live Auto-Refresh (SSE) Rule for New Features

Whenever adding or modifying a feature that mutates user-visible data across Brief4you (FastAPI backend, Web App, Chrome Extension, iOS App + Share Extension, or future Android App), follow the SSE live-sync pattern:

1. **Backend (`backend/app/events.py`):**
   - After every successful `db.commit()` in any mutation route or background worker, call `events.notify(user_id, *domains)` using the relevant domain(s): `"links"`, `"projects"`, `"rss"`, `"podcasts"`, `"queue"`, `"messages"`, `"me"`.
   - If the new feature introduces a brand-new user-visible domain, add it to `VALID_DOMAINS` in `events.py`, `SyncDomain` / `VALID_DOMAINS` in `web/src/events.ts`, and `handleLiveDomains(...)` in `ios/MyTestApp/AppModel.swift` (and the Android client once built).
   - Never inject `Depends(get_db)` into `GET /api/events` or hold a DB session open during streaming.

2. **Web App (`web/src/`):**
   - Subscribe via `connectEvents(...)` in `App.tsx` (do not add ad-hoc polling intervals).
   - New pages/components that hold their own fetched state must accept an optional `refreshKey?: number` prop and perform a **silent** reload (no blocking spinner, no error banner on transient failures, no closing open modals/players/forms or resetting search/scroll state).

3. **Chrome Extension (`web/extension/src/`):**
   - Handle any new domain in `SidePanel.tsx`'s `connectEvents(...)` callback and pass `refreshKey` to views that need silent in-place updates without clearing pending selections.

4. **iOS App & Share Extension (`ios/`):**
   - Any new model's `load(...)` must support `silent: Bool = false` (skip `isLoading` toggle and non-401 error banners when `silent == true`).
   - Dispatch the domain in `AppModel.handleLiveDomains(...)` and `AppModel.syncOnForeground(...)`.
   - If the Share Extension mutates data, call `AppGroup.markExternalMutation()` after saving so the main app refreshes immediately on return.

5. **Android App (`android/`, future):**
   - Connect to `GET /api/events` only while in foreground, handle all `VALID_DOMAINS` silently without spinners/error flashes, and refresh on foreground resume.
