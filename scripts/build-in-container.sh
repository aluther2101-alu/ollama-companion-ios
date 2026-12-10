#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
IMAGE_NAME="${IMAGE_NAME:-ollama-companion-ios-builder:latest}"
CACHE_VOLUME="${CACHE_VOLUME:-ollama-companion-ios-swift-cache}"

# Select container engine (override via CONTAINER_ENGINE=podman or CONTAINER_ENGINE=docker)
if [[ -n "${CONTAINER_ENGINE:-}" ]]; then
    ENGINE="${CONTAINER_ENGINE}"
elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    ENGINE="docker"
elif command -v podman >/dev/null 2>&1; then
    ENGINE="podman"
else
    echo "Fehler: Weder ein laufender Docker-Daemon noch Podman wurde gefunden." >&2
    exit 1
fi

echo "==> Verwende Container-Engine: ${ENGINE}"

if ! "${ENGINE}" image inspect "${IMAGE_NAME}" >/dev/null 2>&1 || [[ "${REBUILD_IMAGE:-0}" == "1" ]]; then
    echo "==> Baue Swift-6-Container-Image ${IMAGE_NAME} ..."
    "${ENGINE}" build -t "${IMAGE_NAME}" -f "${PROJECT_DIR}/docker/Dockerfile" "${PROJECT_DIR}"
fi

"${ENGINE}" volume create "${CACHE_VOLUME}" >/dev/null

USER_FLAGS=()
VOLUME_SUFFIX=""
if [[ "${ENGINE}" == "podman" ]]; then
    USER_FLAGS=(--userns=keep-id)
    VOLUME_SUFFIX=":Z"
else
    ROOTLESS="$("${ENGINE}" info --format '{{.SecurityOptions}}' 2>/dev/null || true)"
    if [[ "${ROOTLESS}" != *"rootless"* ]]; then
        "${ENGINE}" run --rm -v "${CACHE_VOLUME}:/swift-cache" "${IMAGE_NAME}" chmod 1777 /swift-cache
        USER_FLAGS=(--user "$(id -u):$(id -g)")
    fi
fi

echo "==> Starte Swift-6-Build & Gov-Guardrails im Container ..."
"${ENGINE}" run --rm \
    "${USER_FLAGS[@]}" \
    -e HOME=/tmp \
    -e SWIFT_BUILD_DIR=/swift-cache/build \
    -v "${PROJECT_DIR}:/workspace${VOLUME_SUFFIX}" \
    -v "${CACHE_VOLUME}:/swift-cache" \
    -w /workspace \
    "${IMAGE_NAME}" \
    bash ./scripts/verify-inside-container.sh "$@"

echo ""
echo "==> Container-Verifikation erfolgreich abgeschlossen!"
echo "    Xcode-Projekt:   ${PROJECT_DIR}/OllamaCompanion.xcodeproj"
echo "    Coverage-Report: ${PROJECT_DIR}/build/reports/coverage-summary.json"
