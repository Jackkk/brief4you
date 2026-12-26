# Brief4you — Release & External Setup Checklist

Temporary checklist for items that require external dashboards, manual device testing, or store submission. Archive or delete after public launch.

## Completed
- [x] Official **Logo B** assets across Web, Chrome Extension, and iOS (`BrandMark`, `AppIcon-1024`).
- [x] **Brief Ribbon** design system, light/dark tokens, dark-violet audio readers, `Library · Feeds · Projects · Podcasts` naming, neutral **`Private Podcast Feed`** wording (no `CarPlay`).
- [x] Instant accessible `[data-tip]` tooltips across Web & Chrome buttons; plain-language **`+ Add to podcast` / `In podcast (n)`** labels.
- [x] Web: Bell icon, header hygiene, `Podcasts` 3 sub-tabs, no silent auto-downloads, in-app Delete `ConfirmDialog`, updated landing copy, enriched `ProfilePage`, Chrome tab favicon (`/favicon.png?v=b`), freshly packaged `frontend/public/downloads/brief4you-chrome-extension.zip`.
- [x] Chrome Extension: single-CTA webpage card + collapsed `More options`, honors `me.auto_analyze_on_capture`.
- [x] iOS: native bottom `TabView`, dark-violet `Private Podcast Feed` card, Share Extension `debugSection` removed, `autoAnalyzeOnCapture` decoded.
- [x] Admin toggle for **Auto-analyze on capture** (`Admin` → `RSS & plans` → Section 4).
- [x] In-app **Delete Account** (`DELETE /api/me`, Web `ProfilePage`, iOS `ProfileView` — Apple Guideline 5.1.1(v)).
- [x] Legacy shared `X-API-Key` fallback disabled in `backend/app/auth.py`.
- [x] Live cross-client auto-refresh via SSE (`GET /api/events`) across FastAPI backend, Web App, Chrome Extension, and iOS App + Share Extension (with silent UI updates and Render free-tier visibility/idle sleep guards).

## Pending Before App Store / Public Launch
- [ ] **Sign in with Apple (Apple Guideline 4.8):**
  1. In **Apple Developer Portal**, enable **Sign in with Apple** on the `MyTestApp` App ID (and configure Services ID / key if Neon Auth requires it).
  2. In **Xcode** → `MyTestApp` target → **Signing & Capabilities** → **`+ Capability`** → add **Sign in with Apple**.
  3. Enable **Apple** as a sign-in provider in **Neon Auth**.
  4. Wire the **Sign in with Apple** button into `SignInView.swift` and `/mobile-login`.
- [ ] **Rotate / delete `API_KEY` on Render:** The backend no longer accepts it (`auth.py`), so remove `API_KEY` from Render environment variables.
- [ ] **Manual device verification:**
  - Open `MyTestApp/MyTestApp.xcodeproj` in **Xcode**, build/run on Simulator or iPhone, and verify Logo B icon, bottom `TabView`, dark-violet `Private Podcast Feed`, and Delete Account dialog.
  - Reload the unpacked extension from `frontend/public/downloads/brief4you-chrome-extension.zip` in `chrome://extensions` (verify Logo B icon, single-CTA webpage card, and `auto_analyze_on_capture`).
  - Verify live paid-provider calls (TranscriptAPI, Gemini, R2 PDF upload/download, scanned PDF visual reading) when ready.
- [ ] **Chrome Web Store submission (optional):** Provide one-line justifications for `optional_host_permissions` (`https://*/*`, `http://*/*` — user-confirmed protected PDF download) and verify Privacy Policy URL.
- [ ] **Store assets:** Regenerate store screenshots with **Logo B** and dark-violet audio cards, and rebuild any standalone store zip before uploading.
