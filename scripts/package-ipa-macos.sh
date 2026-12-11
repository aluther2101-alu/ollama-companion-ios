#!/usr/bin/env bash
set -euo pipefail

# Baut auf macOS (Xcode 16+) ein installierbares ARM64-iOS-Paket (.ipa)
# Analog zu app/build/outputs/apk/... im Android-Referenzprojekt liegt das Ergebnis unter:
#   build/outputs/ipa/OllamaCompanion-unsigned.ipa

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_DIR}"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Hinweis: Das Linken einer ARM64-iOS-.ipa erfordert das Apple iOS SDK (macOS mit Xcode 16+" >&2
    echo "         oder die hinterlegte GitHub-Actions-Pipeline unter .github/workflows/build-ios.yml)." >&2
    exit 1
fi

if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate
else
    python3 ./scripts/generate-xcodeproj.py
fi

echo "==> Kompiliere native ARM64-iOS-App (Release, iphoneos) ..."
xcodebuild \
    -project OllamaCompanion.xcodeproj \
    -scheme OllamaCompanion \
    -configuration Release \
    -sdk iphoneos \
    -destination "generic/platform=iOS" \
    -derivedDataPath build/DerivedDataDevice \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    AD_HOC_CODE_SIGNING_ALLOWED=YES \
    build

APP_BUNDLE="build/DerivedDataDevice/Build/Products/Release-iphoneos/OllamaCompanion.app"
IPA_STAGE="build/ipa-stage"
IPA_OUT_DIR="build/outputs/ipa"
IPA_FILE="${IPA_OUT_DIR}/OllamaCompanion-unsigned.ipa"

rm -rf "${IPA_STAGE}"
mkdir -p "${IPA_STAGE}/Payload" "${IPA_OUT_DIR}"
cp -R "${APP_BUNDLE}" "${IPA_STAGE}/Payload/OllamaCompanion.app"

(
    cd "${IPA_STAGE}"
    zip -qry "${PROJECT_DIR}/${IPA_FILE}" Payload
)

echo "==> IPA erfolgreich erstellt:"
echo "    ${PROJECT_DIR}/${IPA_FILE}"
