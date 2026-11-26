#!/usr/bin/env bash
set -euo pipefail

# MangaFlow — Native iOS (iPhone arm64, Release) Archive & IPA Builder
# Usage on macOS with Xcode 16+:
#   ./scripts/build_ipa.sh [TEAM_ID] [adhoc|development|appstore]

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="${ROOT_DIR}/MangaFlow.xcodeproj"
SCHEME="MangaFlow"
CONFIGURATION="Release"
ARCHIVE_PATH="${ROOT_DIR}/build/MangaFlow.xcarchive"
EXPORT_DIR="${ROOT_DIR}/build/export"
DIST_DIR="${ROOT_DIR}/dist"

TEAM_ID="${1:-${DEVELOPMENT_TEAM:-}}"
EXPORT_METHOD="${2:-adhoc}"

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "ERROR: xcodebuild not found. iOS arm64 compilation requires macOS with Xcode 16.0+ installed." >&2
  exit 1
fi

mkdir -p "${ROOT_DIR}/build" "${DIST_DIR}"
rm -rf "${ARCHIVE_PATH}" "${EXPORT_DIR}"

case "${EXPORT_METHOD}" in
  appstore)    EXPORT_PLIST="${ROOT_DIR}/signing/ExportOptions-AppStore.plist" ;;
  development) EXPORT_PLIST="${ROOT_DIR}/signing/ExportOptions-Development.plist" ;;
  *)           EXPORT_PLIST="${ROOT_DIR}/signing/ExportOptions-AdHoc.plist" ;;
esac

echo "==> Inspecting available Apple Code Signing identities..."
VALID_IDENTITIES="$( (security find-identity -v -p codesigning 2>/dev/null || true) | awk '/valid identities found/{print $1}' | head -n1 )"

if [[ -n "${TEAM_ID}" && "${VALID_IDENTITIES:-0}" -gt 0 ]]; then
  echo "==> Found ${VALID_IDENTITIES} signing identity(ies). Archiving signed Release arm64 build for Team ${TEAM_ID}..."
  xcodebuild archive \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -destination "generic/platform=iOS" \
    -archivePath "${ARCHIVE_PATH}" \
    ARCHS=arm64 \
    ONLY_ACTIVE_ARCH=NO \
    DEVELOPMENT_TEAM="${TEAM_ID}" \
    CODE_SIGN_STYLE=Automatic \
    -allowProvisioningUpdates

  echo "==> Exporting signed installable IPA via ${EXPORT_PLIST}..."
  xcodebuild -exportArchive \
    -archivePath "${ARCHIVE_PATH}" \
    -exportPath "${EXPORT_DIR}" \
    -exportOptionsPlist "${EXPORT_PLIST}" \
    -allowProvisioningUpdates

  FOUND_IPA="$(find "${EXPORT_DIR}" -maxdepth 1 -name '*.ipa' | head -n1)"
  if [[ -z "${FOUND_IPA}" ]]; then
    echo "ERROR: xcodebuild -exportArchive finished without producing an .ipa file." >&2
    exit 1
  fi

  cp -f "${FOUND_IPA}" "${DIST_DIR}/MangaFlow.ipa"

  APP_BIN="${ARCHIVE_PATH}/Products/Applications/MangaFlow.app/MangaFlow"
  echo "==> Verifying Mach-O architecture (must be arm64 iOS hardware, NOT simulator):"
  lipo -archs "${APP_BIN}"
  codesign -dvvv "${ARCHIVE_PATH}/Products/Applications/MangaFlow.app" 2>&1 | head -n 8

  echo "SUCCESS: Signed installable IPA exported to ${DIST_DIR}/MangaFlow.ipa"
else
  echo "==> WARNING: No Apple Developer Team ID or code-signing identity detected on this machine."
  echo "==> Building & archiving hardware Release (arm64, iphoneos) with CODE_SIGNING_ALLOWED=NO..."
  xcodebuild archive \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -destination "generic/platform=iOS" \
    -archivePath "${ARCHIVE_PATH}" \
    ARCHS=arm64 \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY=""

  APP_BUNDLE="${ARCHIVE_PATH}/Products/Applications/MangaFlow.app"
  APP_BIN="${APP_BUNDLE}/MangaFlow"

  echo "==> Verifying Mach-O binary architecture:"
  ARCH_OUT="$(lipo -archs "${APP_BIN}")"
  echo "    Architectures: ${ARCH_OUT}"
  if [[ "${ARCH_OUT}" != *"arm64"* ]]; then
    echo "ERROR: Expected arm64 hardware binary, got ${ARCH_OUT}" >&2
    exit 1
  fi

  STAGE_DIR="${ROOT_DIR}/build/unsigned_stage"
  rm -rf "${STAGE_DIR}"
  mkdir -p "${STAGE_DIR}/Payload"
  cp -R "${APP_BUNDLE}" "${STAGE_DIR}/Payload/MangaFlow.app"
  (cd "${STAGE_DIR}" && /usr/bin/zip -qry "${DIST_DIR}/MangaFlow-unsigned.ipa" Payload)
  rm -rf "${STAGE_DIR}"

  echo "NOTE: Compiled real arm64 Release application bundle to ${DIST_DIR}/MangaFlow-unsigned.ipa"
  echo "      This IPA is NOT code-signed yet. Sign it in Xcode with an Apple Developer Team or sideload via Sideloadly / AltStore."
fi
