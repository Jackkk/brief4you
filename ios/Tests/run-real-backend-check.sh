#!/bin/bash
# Runs RealBackendTests (the app's LinksAPI) against the real links-app backend, started locally on SQLite.
#   Tests/run-real-backend-check.sh [path-to-links-app] [simulator-udid]
# Optional: REAL_ONLY_TESTING="-only-testing:UnitTests/RealBackendTests/testMediaAgainstRealBackend" runs one test.
# Safe by design: the backend runs from a copy in $WORK with its own SQLite file, no DATABASE_URL, no Neon,
# no TranscriptAPI/Gemini keys (cached analyses are seeded; the summary exercises the LLM-failure path),
# and a random throwaway API_KEY that only exists for this run. Config.swift in the repo is never touched.
# Podcasts: the real routes, worker, budget and MP3 storage, with fake voices (Tests/real-backend/serve_with_fake_voices.py):
# no Google/Fish key, and every outgoing connection that isn't to this computer is refused.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND_REPO="$(cd "${1:-$ROOT/../links-app}" && pwd)"
WORK="${WORK:-/tmp/mytestapp-real}"
PORT="${REAL_PORT:-8767}"
DEVICE="${2:-$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; print(next(d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r))')}"
PYTHON="$BACKEND_REPO/.venv/bin/python"
OWNER="owner@example.com"

rm -rf "$WORK" && mkdir -p "$WORK"
rsync -a --exclude __pycache__ --exclude 'links.db' "$BACKEND_REPO/backend/" "$WORK/backend/"
KEY="$(python3 -c 'import secrets; print("local-" + secrets.token_hex(16))')"

# App copy: blank the real key, then use the throwaway one.
rsync -a --exclude .git --exclude '*.xcodeproj' --exclude .DS_Store "$ROOT/" "$WORK/app/"
LOCAL_KEY="$KEY" python3 - "$WORK/app/Shared/Config.swift" <<'PY'
import os, re, sys, pathlib
p = pathlib.Path(sys.argv[1])
p.write_text(re.sub(r'(static let apiKey\s*=\s*)"[^"]*"', lambda m: m.group(1) + '"' + os.environ["LOCAL_KEY"] + '"', p.read_text()))
PY
cp "$WORK/app/Tests/project.yml" "$WORK/app/project.yml"
(cd "$WORK/app" && xcodegen generate --quiet)

ENV=(env -u DATABASE_URL -u NEON_AUTH_URL -u GEMINI_API_KEY -u TRANSCRIPT_API_KEY -u FISH_API_KEY
     -u S3_BUCKET -u S3_ACCESS_KEY_ID -u S3_SECRET_ACCESS_KEY -u S3_ENDPOINT_URL
     API_KEY="$KEY" LEGACY_OWNER_EMAIL="$OWNER" ADMIN_EMAILS="$OWNER" PODCAST_LOCAL_STORAGE_DIR="$WORK/audio")

# The server's own startup creates the tables and the default prompts.
(cd "$WORK" && exec "${ENV[@]}" "$PYTHON" app/Tests/real-backend/serve_with_fake_voices.py "$PORT" >"$WORK/backend.log" 2>&1) &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
for _ in $(seq 40); do curl -fs "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break; sleep 0.5; done

# The owner (the X-API-Key user) and cached analyses for the two test videos: no TranscriptAPI or Gemini call.
(cd "$WORK" && "${ENV[@]}" "$PYTHON" - "$OWNER" <<'PY'
import sys
sys.path.insert(0, "backend")
from app.database import SessionLocal
from app.models import Link, User, VideoAnalysis
db = SessionLocal()
db.add(User(id="owner-1", email=sys.argv[1], email_verified=True, name="Owner", language="en"))
# The last two are for the podcast test only.
for video in ("zjkBMFhNj_g", "aircAruvnKk", "kCc8FmEb1nY", "bCz4OMemCcA"):
    db.add(VideoAnalysis(video_id=video, language="en", status="done", model="seeded",
                         sections=[{"prompt_id": 1, "title": "Summary", "content": f"Seeded analysis of {video}."}]))
# A saved link whose analysis failed: adding it to projects must not re-run the analysis.
db.add(VideoAnalysis(video_id="wjZofJX0v4M", language="en", status="error", error="Seeded failure", sections=[]))
db.add(Link(user_id="owner-1", url="https://www.youtube.com/watch?v=wjZofJX0v4M", title="Failed video", language="en"))
db.commit()
PY
)

xcrun simctl uninstall "$DEVICE" com.example999.MyTestApp || true
xcrun simctl keychain "$DEVICE" reset

STATUS=0
TEST_RUNNER_REAL_BACKEND_URL="http://127.0.0.1:$PORT" xcodebuild test \
  -project "$WORK/app/MyTestAppTests.xcodeproj" -scheme MyTestAppTests -destination "id=$DEVICE" \
  ${REAL_ONLY_TESTING:--only-testing:UnitTests/RealBackendTests} -derivedDataPath "$WORK/dd" >"$WORK/test.log" 2>&1 || STATUS=$?
grep -E "Test Case .*(passed|failed|skipped)|error:|TEST (SUCCEEDED|FAILED)" "$WORK/test.log" | sort -u || true
echo "Analysis runs started during the check (expected 0): $(cd "$WORK" && "${ENV[@]}" "$PYTHON" -c 'import sys; sys.path.insert(0, "backend"); from app.database import SessionLocal; from app.models import AnalysisRun; print(SessionLocal().query(AnalysisRun).count())')"
echo "Outgoing connections refused (expected 0): $(grep -c "outgoing connection" "$WORK/backend.log" || true)"
grep -E '" [0-9]{3}' "$WORK/backend.log" | sed -E 's/.*"(GET|POST|PUT|PATCH|DELETE) ([^ ]*) [^"]*" ([0-9]{3}).*/\3 \1 \2/' || true
exit $STATUS
