# Brief4you for Android (planned)

Placeholder directory for the future native Android app (Kotlin / Jetpack Compose).

When starting Android development:
- Connect to the same FastAPI backend API (`backend/`).
- Follow the design tokens in [`../docs/design-tokens.json`](../docs/design-tokens.json) and guidelines in [`../docs/design.md`](../docs/design.md).
- Implement live cross-client auto-refresh via `GET /api/events` (SSE) following [`../.agents/rules/sse-live-sync.md`](../.agents/rules/sse-live-sync.md).
- Reuse the OAuth PKCE flow (`/mobile-login` → `/api/auth/mobile/authorize` → `/api/auth/mobile/token`) documented in [`../docs/architecture.md`](../docs/architecture.md).
- Manage Android versioning independently via `versionName` and `versionCode` in `android/app/build.gradle.kts`.
