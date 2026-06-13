#!/usr/bin/env bash
#
# package.sh — build a distributable Notion Agent: Release .app -> .zip + .dmg.
#
# Usage:
#   scripts/package.sh
#
# Signing (optional): the project defaults to ad-hoc signing ("-"). For a real
# Developer ID build, export these before running — they are forwarded to
# xcodebuild and override the project defaults:
#   DEVELOPMENT_TEAM=ABCDE12345 \
#   CODE_SIGN_IDENTITY="Developer ID Application" \
#   scripts/package.sh
#
# Notarization (optional): runs only when ALL THREE are set:
#   APPLE_TEAM_ID, APPLE_ID, APPLE_APP_PASSWORD (app-specific password)

set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="NotionAgent"
VOLUME_NAME="Notion Agent"
DERIVED_DATA="build/DerivedData"
DIST="dist"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' NotionAgent/Resources/Info.plist)"
ZIP_PATH="${DIST}/${APP_NAME}-${VERSION}.zip"
DMG_PATH="${DIST}/${APP_NAME}-${VERSION}.dmg"

echo "==> Packaging ${APP_NAME} ${VERSION}"

# ---------------------------------------------------------------------------
# 1. Generate the Xcode project if needed
# ---------------------------------------------------------------------------
if [[ ! -d "${APP_NAME}.xcodeproj" ]]; then
  echo "==> ${APP_NAME}.xcodeproj missing — running xcodegen"
  xcodegen
fi

# ---------------------------------------------------------------------------
# 2. Build Release
# ---------------------------------------------------------------------------
SIGNING_ARGS=()
[[ -n "${DEVELOPMENT_TEAM:-}" ]] && SIGNING_ARGS+=("DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}")
[[ -n "${CODE_SIGN_IDENTITY:-}" ]] && SIGNING_ARGS+=("CODE_SIGN_IDENTITY=${CODE_SIGN_IDENTITY}")
if [[ ${#SIGNING_ARGS[@]} -gt 0 ]]; then
  echo "==> Building Release (signing overrides: ${SIGNING_ARGS[*]})"
else
  echo "==> Building Release (ad-hoc signing)"
fi

xcodebuild \
  -project "${APP_NAME}.xcodeproj" \
  -scheme "${APP_NAME}" \
  -configuration Release \
  -derivedDataPath "${DERIVED_DATA}" \
  ${SIGNING_ARGS[@]+"${SIGNING_ARGS[@]}"} \
  build | grep -E "^\*\*|error:" || true

APP_SRC="${DERIVED_DATA}/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "${APP_SRC}" ]]; then
  echo "error: build did not produce ${APP_SRC}" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 3. Stage into dist/
# ---------------------------------------------------------------------------
echo "==> Staging into ${DIST}/"
rm -rf "${DIST}"
mkdir -p "${DIST}"
ditto "${APP_SRC}" "${DIST}/${APP_NAME}.app"

# ---------------------------------------------------------------------------
# 4. Zip (also the artifact submitted for notarization)
# ---------------------------------------------------------------------------
echo "==> Creating ${ZIP_PATH}"
ditto -c -k --keepParent "${DIST}/${APP_NAME}.app" "${ZIP_PATH}"

# ---------------------------------------------------------------------------
# 5. Notarization (OPTIONAL — requires Developer ID signing above)
# ---------------------------------------------------------------------------
if [[ -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
  echo "==> Notarizing (this can take a few minutes)"
  xcrun notarytool submit "${ZIP_PATH}" \
    --apple-id "${APPLE_ID}" \
    --team-id "${APPLE_TEAM_ID}" \
    --password "${APPLE_APP_PASSWORD}" \
    --wait
  echo "==> Stapling ticket to the app"
  xcrun stapler staple "${DIST}/${APP_NAME}.app"
  # Re-zip so the shipped zip contains the stapled app.
  rm -f "${ZIP_PATH}"
  ditto -c -k --keepParent "${DIST}/${APP_NAME}.app" "${ZIP_PATH}"
else
  echo "==> Skipping notarization (set APPLE_TEAM_ID, APPLE_ID, APPLE_APP_PASSWORD to enable)"
fi

# ---------------------------------------------------------------------------
# 6. DMG (built from the possibly-stapled app)
# ---------------------------------------------------------------------------
echo "==> Creating ${DMG_PATH}"
DMG_STAGE="$(mktemp -d /tmp/${APP_NAME}-dmg.XXXXXX)"
trap 'rm -rf "${DMG_STAGE}"' EXIT
ditto "${DIST}/${APP_NAME}.app" "${DMG_STAGE}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create \
  -volname "${VOLUME_NAME}" \
  -srcfolder "${DMG_STAGE}" \
  -ov -format UDZO \
  "${DMG_PATH}" >/dev/null

echo ""
echo "==> Done"
ls -lh "${ZIP_PATH}" "${DMG_PATH}"
