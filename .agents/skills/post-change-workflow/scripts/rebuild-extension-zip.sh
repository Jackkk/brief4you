#!/usr/bin/env bash
set -euo pipefail

# Rebuild the Brief4you Chrome extension and cleanly repackage the downloadable zip
# without OneDrive duplicate/conflict folders or macOS metadata files.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WEB_DIR="${REPO_ROOT}/web"
DIST_DIR="${WEB_DIR}/dist-extension"
ZIP_PATH="${WEB_DIR}/public/downloads/brief4you-chrome-extension.zip"
TMP_ZIP="/tmp/brief4you-chrome-extension.$$.zip"

echo "==> Building Chrome extension in ${WEB_DIR}"
cd "${WEB_DIR}"
npm run build:extension

if [[ ! -d "${DIST_DIR}" ]]; then
  echo "ERROR: ${DIST_DIR} was not created." >&2
  exit 1
fi

echo "==> Creating clean zip at ${TMP_ZIP}"
rm -f "${TMP_ZIP}"
(
  cd "${DIST_DIR}"
  zip -r -X "${TMP_ZIP}" . \
    -x "*.DS_Store" \
    -x "__MACOSX/*" \
    -x "*[[:space:]]2" \
    -x "*[[:space:]]2/*"
)

mkdir -p "$(dirname "${ZIP_PATH}")"
rm -f "${ZIP_PATH}"
mv "${TMP_ZIP}" "${ZIP_PATH}"

echo "==> Rebuilt ${ZIP_PATH} ($(wc -c < "${ZIP_PATH}" | tr -d ' ') bytes)"
echo "==> Contents:"
unzip -l "${ZIP_PATH}"
