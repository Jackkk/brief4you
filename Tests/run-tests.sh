#!/bin/bash
# Runs the unit and UI tests against the local mock server, never the real backend.
#   Tests/run-tests.sh [simulator-udid]
# Needs XcodeGen (brew install xcodegen). Screenshots are exported to $WORK/screenshots.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-/tmp/mytestapp-tests}"
PORT="${MOCK_PORT:-8766}"
DEVICE="${1:-$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; print(next(d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r))')}"

rm -rf "$WORK" && mkdir -p "$WORK"
rsync -a --exclude .git --exclude '*.xcodeproj' --exclude .DS_Store "$ROOT/" "$WORK/"
# The copy never holds the real API key: the tests sign in with the mock's Google flow instead.
python3 - "$WORK/Shared/Config.swift" <<'PY'
import re, sys, pathlib
p = pathlib.Path(sys.argv[1])
p.write_text(re.sub(r'(static let apiKey\s*=\s*)"[^"]*"', r'\1""', p.read_text()))
PY
cp "$WORK/Tests/project.yml" "$WORK/project.yml"
sed -i '' "s#http://127.0.0.1:8766#http://127.0.0.1:$PORT#" "$WORK"/Tests/UITests/*.swift
(cd "$WORK" && xcodegen generate --quiet)

python3 "$WORK/Tests/mock/mock_documents.py" "$PORT" 2>"$WORK/mock.log" &
MOCK=$!
trap 'kill $MOCK 2>/dev/null' EXIT
for _ in $(seq 30); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.5; done

# Fresh state: no app, no saved sign-in token.
for id in com.example999.MyTestApp com.example999.MyTestApp.ShareHost; do xcrun simctl uninstall "$DEVICE" "$id" || true; done
xcrun simctl keychain "$DEVICE" reset

STATUS=0
# Optional: ONLY_TESTING="UITests/PDFUITests UnitTests" runs a subset.
ONLY=()
for t in ${ONLY_TESTING:-}; do ONLY+=("-only-testing:$t"); done
xcodebuild test -project "$WORK/MyTestAppTests.xcodeproj" -scheme MyTestAppTests \
  -destination "id=$DEVICE" -derivedDataPath "$WORK/dd" -resultBundlePath "$WORK/results.xcresult" \
  ${ONLY[@]+"${ONLY[@]}"} >"$WORK/test.log" 2>&1 || STATUS=$?
grep -E "Test Case .*(passed|failed)|error:|TEST (SUCCEEDED|FAILED)|Executed" "$WORK/test.log" | sort -u || true

mkdir -p "$WORK/screenshots"
xcrun xcresulttool export attachments --path "$WORK/results.xcresult" --output-path "$WORK/screenshots" >/dev/null
python3 - "$WORK/screenshots" <<'PY'
import json, pathlib, sys
d = pathlib.Path(sys.argv[1])
for test in json.loads((d / "manifest.json").read_text()):
    for a in test["attachments"]:
        src = d / a["exportedFileName"]
        if src.exists() and a.get("suggestedHumanReadableName"):
            src.rename(d / (a["suggestedHumanReadableName"].split("_0_")[0] + src.suffix))
PY
ls "$WORK/screenshots"
exit $STATUS
