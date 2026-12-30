---
name: post-change-workflow
description: >-
  Run Brief4you's post-change checklist after modifying code in brief4you/: update
  canonical docs in place, rebuild and cleanly repackage the Chrome extension zip
  when affected, run Python backend tests using brief4you/.venv, verify web/iOS
  changes, and handle authorized git commit/push requests. Use after every code
  change in brief4you/.
---

# Brief4you Post-Change Workflow

Run the relevant steps below after **every** code change in `brief4you/`. Skip steps only when the changed files clearly do not touch that area, and briefly state what you ran vs. skipped in your final summary.

## 1. Update Canonical Documentation (In Place)

Follow [`docs/README.md`](../../../docs/README.md): **one topic, one canonical home** — edit in place, English only, **never** append dated changelog sections (Git tracks history).

| Doc | Update When Changing |
|---|---|
| `docs/product.md` | Features, scope, user-facing behavior, requirements |
| `docs/architecture.md` | API routes, services, source map, workflows, deployment, SSE events |
| `docs/database.md` | SQLAlchemy models, tables, columns, migrations, R2/storage keys |
| `docs/design.md` | UI screens, copy rules, component specs, navigation, motion |
| `docs/design-tokens.json` | Colors, gradients, typography, spacing, radii, shadows, motion tokens |
| `docs/release-checklist.md` | Manual device/store launch items that become done or newly required |

## 2. Sync UI Texts with Admin Texts & Database (When Any Text Changes)

Whenever user-visible text elements are **created, updated, or deleted** (on `shared`, `web`, `extension`, `ios`, or `android`), keep the Admin Texts editor (`web/src/components/TextsAdminPage.tsx`, `/api/admin/texts`, `/api/texts`) and its backing database layer completely in sync:

- **Seed catalog (`backend/app/data/ui_texts_seed.json`):**
  - **Created:** Add the entry with `key`, `platform` (`shared` | `web` | `extension` | `ios` | `android`), `screen`, both `en` and `fr` strings (and optional `max_length`), preserving exact format placeholders (`{name}`, `%@`, `%d`, etc.).
  - **Updated:** Update the default `en`/`fr` values in `ui_texts_seed.json`. Because `text_service.seed_if_missing(db)` only inserts *missing* `(key, platform, lang)` rows, also update `ui_texts.default_value` (and `ui_texts.value` where it was not customized by an admin) in the DB / startup migration when existing defaults change — never overwrite deliberate admin overrides without intent.
  - **Deleted:** Remove the obsolete entry from `ui_texts_seed.json` **and** remove the orphaned rows from `ui_texts` (and `ui_text_history` if appropriate) via a safe migration or cleanup step so removed keys no longer linger in the Admin Texts editor.
- **Admin Texts page & backend contract:**
  - Verify `web/src/components/TextsAdminPage.tsx`, `backend/app/text_service.py`, and `backend/app/text_routes.py` reflect any new platform, screen grouping, placeholder rules, or schema changes (e.g. `UiText`, `UiTextHistory`, `AppMeta` version key `ui_texts_version`).
  - Ensure any DB write affecting `ui_texts` bumps `ui_texts_version`, calls `text_service.invalidate_cache()`, and emits `events.notify_all("texts")` so clients and ETag caches refresh immediately.
  - Update `backend/tests/test_texts.py` if behavior, schema, or seeding logic changes.

## 3. Run Backend Python Tests (Using Project `.venv`)

Whenever `backend/**`, `requirements*.txt`, or shared API contracts change, run pytest with the project's virtual environment (uses mocked providers and SQLite fallback when `DATABASE_URL` is unset):

```bash
cd brief4you && .venv/bin/python -m pytest
```

- Always use `.venv/bin/python` (do not use system `python3` or create another venv).
- For fast iteration you may run a targeted test file first (e.g. `.venv/bin/python -m pytest backend/tests/test_texts.py`), then run the full suite before wrapping up.

## 4. Rebuild Web Frontend (When Affected)

Whenever `web/src/**`, `web/index.html`, or `web/package.json` changes:

```bash
cd brief4you/web && npm run build
```

This runs `tsc --noEmit && vite build` to catch TypeScript and bundling issues.

## 5. Rebuild Chrome Extension Zip (When Needed)

Rebuild and repackage `web/public/downloads/brief4you-chrome-extension.zip` whenever any change touches:
- `web/extension/**`
- Shared `web/src/` modules imported by the extension (e.g. `api.ts`, `types.ts`, `events.ts`, `auth.ts`, `i18n.tsx`, `timeReclaimed.ts`, `displaySettings.ts`, or shared components under `web/src/components/`).

Run the helper script (removes old zip and avoids OneDrive duplicate folders / `.DS_Store`):

```bash
brief4you/.agents/skills/post-change-workflow/scripts/rebuild-extension-zip.sh
```

Verify from the printed `unzip -l` output that there are no `.DS_Store` entries, `__MACOSX/`, or OneDrive duplicate folders (e.g. `assets 2/`, `chunks 2/`).

> Tip: Do **not** bump `web/extension/manifest.json` version unless the user asks for a release bump. For Chrome Web Store uploads, use `npm run build:extension:store` separately (strips `key`).

## 6. Cross-Cutting Project Checks

- **SSE Live Sync:** If a change mutates user-visible data, verify the `sse-live-sync.md` rule (`events.notify(user_id, *domains)` after `db.commit()`, silent `refreshKey` updates on Web/Extension, `silent: Bool` and `AppGroup.markExternalMutation()` on iOS).
- **iOS Changes (`ios/**`):** Watch for Swift 6 strict-concurrency issues (e.g. `Sendable`, `NSLock`, async APIs) and avoid unintentional noise in `ios/Shared/Localizable.xcstrings`. Note if manual Xcode build/device verification is still required.
- **Independent Versioning:** Brief4you versions 4 units independently (`VERSION` + `web/package.json` for Web+Backend, `web/extension/manifest.json` for Chrome Extension, Xcode settings for iOS, future Android). Keep `VERSION` and `web/package.json` in sync when bumping Web+Backend, and never bump versions unprompted.
- **Keep This Skill & Rules in Sync:** Whenever project rules, conventions, or core workflows change (for example, how UI text elements, SSE domains, docs, builds, or tests are managed), update this `SKILL.md`, its helper scripts, and the paired `always_on` rules in `.agents/rules/` so they stay accurate.
- **Workspace Hygiene:** Always run `git -C brief4you status --short` before finishing so stray files (`.DS_Store`, `.env`, OneDrive conflict copies, unrelated `package-lock.json` / `Localizable.xcstrings` edits) are caught and not accidentally staged.

## 7. Git Commit & Push Policy

- **Pre-authorized on request:** The user grants permission to run `git commit` and `git push` **every time they ask for it** — no extra confirmation needed once requested.
- **Never auto-commit or auto-push** when the user did not ask to commit/push.
- When committing/pushing:
  1. Inspect `git -C brief4you status --short` and `git -C brief4you diff --stat`.
  2. Stage only the intended files (never `.env`, `.DS_Store`, or unrelated dirty files).
  3. Write a concise, descriptive commit message matching recent repo history.
  4. Push to `origin main` and report the commit hash and summary of files pushed.
