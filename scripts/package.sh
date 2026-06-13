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
# Notarization (optional). Preferred: a notarytool keychain profile, which
# keeps the app-specific password out of the process list. One-time setup:
#   xcrun notarytool store-credentials notary-profile \
#     --apple-id you@example.com --team-id ABCDE12345
# then run with NOTARY_KEYCHAIN_PROFILE=notary-profile (or rely on the
# default profile name "notary-profile" by setting NOTARY_KEYCHAIN_PROFILE).
# Fallback: set ALL THREE of APPLE_TEAM_ID, APPLE_ID, APPLE_APP_PASSWORD
# (app-specific password) — note the password then appears in notarytool's
# argv for the duration of the submit, visible to other same-user processes.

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

# Remove any previous build product so a failed compile can't silently get
# packaged as a stale app, and log to a file so xcodebuild's exit status is
# preserved (a `| grep || true` pipeline would swallow a build failure).
APP_SRC="${DERIVED_DATA}/Build/Products/Release/${APP_NAME}.app"
rm -rf "${APP_SRC}"
mkdir -p "${DERIVED_DATA}"
BUILD_LOG="${DERIVED_DATA}/xcodebuild.log"
if ! xcodebuild \
  -project "${APP_NAME}.xcodeproj" \
  -scheme "${APP_NAME}" \
  -configuration Release \
  -derivedDataPath "${DERIVED_DATA}" \
  ${SIGNING_ARGS[@]+"${SIGNING_ARGS[@]}"} \
  build > "${BUILD_LOG}" 2>&1; then
  grep -E "^\*\*|error:" "${BUILD_LOG}" >&2 || true
  echo "error: xcodebuild failed — full log: ${BUILD_LOG}" >&2
  exit 1
fi
grep -E "^\*\*|error:" "${BUILD_LOG}" || true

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
NOTARIZED=0
if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  echo "==> Notarizing with keychain profile ${NOTARY_KEYCHAIN_PROFILE} (this can take a few minutes)"
  xcrun notarytool submit "${ZIP_PATH}" \
    --keychain-profile "${NOTARY_KEYCHAIN_PROFILE}" \
    --wait
  NOTARIZED=1
elif [[ -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
  # Fallback only: --password puts the app-specific password in notarytool's
  # argv for the whole --wait, readable by other same-user processes via ps.
  # Prefer NOTARY_KEYCHAIN_PROFILE (see header).
  echo "==> Notarizing (this can take a few minutes)"
  xcrun notarytool submit "${ZIP_PATH}" \
    --apple-id "${APPLE_ID}" \
    --team-id "${APPLE_TEAM_ID}" \
    --password "${APPLE_APP_PASSWORD}" \
    --wait
  NOTARIZED=1
else
  echo "==> Skipping notarization (set NOTARY_KEYCHAIN_PROFILE — preferred — or APPLE_TEAM_ID, APPLE_ID, APPLE_APP_PASSWORD to enable)"
fi

if [[ "${NOTARIZED}" == "1" ]]; then
  echo "==> Stapling ticket to the app"
  xcrun stapler staple "${DIST}/${APP_NAME}.app"
  # Re-zip so the shipped zip contains the stapled app.
  rm -f "${ZIP_PATH}"
  ditto -c -k --keepParent "${DIST}/${APP_NAME}.app" "${ZIP_PATH}"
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
