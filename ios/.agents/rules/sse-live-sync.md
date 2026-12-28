---
trigger: always_on
---

# Brief4you Live Auto-Refresh (SSE) Rule for New Features (iOS)

Whenever adding or modifying a feature that mutates or displays user-visible data in `MyTestApp`:

1. Any model `load(...)` must accept `silent: Bool = false` so SSE/foreground sync never flashes `isLoading` spinners or transient error banners (still handling `401` sign-out).
2. Wire new domains in `AppModel.handleLiveDomains(...)` and `AppModel.syncOnForeground(...)` (and add the domain to `links-app/backend/app/events.py` if new).
3. Keep `EventStream` connected only while `scenePhase == .active` and stop it immediately on `.background` / `.inactive`.
4. Any mutation performed in `ShareExtension` must call `AppGroup.markExternalMutation()` after saving so the main app refreshes immediately on return.
