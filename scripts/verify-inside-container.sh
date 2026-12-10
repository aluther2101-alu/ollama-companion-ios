#!/usr/bin/env bash
set -euo pipefail

BUILD_PATH="${SWIFT_BUILD_DIR:-/tmp/swift-build}"
MIN_COVERAGE="${MIN_COVERAGE:-80.0}"
mkdir -p "${BUILD_PATH}" build/reports

echo "==> [Stage 0] Secret-Scan (Gitleaks) ..."
if [ -d .git ] && git rev-parse --verify HEAD >/dev/null 2>&1; then
    gitleaks detect --source . --no-banner --redact
else
    gitleaks dir . --no-banner --redact
fi

echo "==> [Stage 1a] SwiftLint SAST & Compliance-Regeln (--strict) ..."
swiftlint lint --strict --config .swiftlint.yml

echo "==> [Stage 1b] Native iOS / SwiftUI AST-Syntaxprüfung (swiftc -parse) ..."
if [ -d Sources/OllamaCompanionIOS ]; then
    mapfile -t IOS_FILES < <(find Sources/OllamaCompanionIOS -name '*.swift' | sort)
    if [ "${#IOS_FILES[@]}" -gt 0 ]; then
        swiftc -parse "${IOS_FILES[@]}"
        echo "    ${#IOS_FILES[@]} iOS/SwiftUI-Quelldateien syntaktisch fehlerfrei geparst."
    fi
fi

echo "==> [Stage 1c] Swift-6-Build & Unit-/Integrationstests (mit Code-Coverage) ..."
swift test --build-path "${BUILD_PATH}" --enable-code-coverage --parallel

echo "==> [Stage 1d] Code-Coverage-Gate (>= ${MIN_COVERAGE} % auf OllamaCompanionCore) ..."
CODECOV_JSON="$(swift test --build-path "${BUILD_PATH}" --show-codecov-path)"
cp "${CODECOV_JSON}" build/reports/codecov-full.json

python3 - "${CODECOV_JSON}" "${MIN_COVERAGE}" <<'PY'
import json
import os
import sys

codecov_path = sys.argv[1]
threshold = float(sys.argv[2])

with open(codecov_path, "r", encoding="utf-8") as fh:
    payload = json.load(fh)

total_lines = 0
covered_lines = 0
per_file = []

for entry in payload.get("data", []):
    for fobj in entry.get("files", []):
        filename = fobj.get("filename", "")
        if "/Sources/OllamaCompanionCore/" not in filename:
            continue
        lines_summary = fobj.get("summary", {}).get("lines", {})
        count = int(lines_summary.get("count", 0))
        covered = int(lines_summary.get("covered", 0))
        pct = float(lines_summary.get("percent", 0.0))
        total_lines += count
        covered_lines += covered
        per_file.append({
            "file": os.path.relpath(filename, "/workspace") if filename.startswith("/workspace") else os.path.basename(filename),
            "lines": count,
            "covered": covered,
            "percent": round(pct, 2),
        })

overall_pct = (covered_lines / total_lines * 100.0) if total_lines > 0 else 0.0
summary = {
    "module": "OllamaCompanionCore",
    "threshold_percent": threshold,
    "overall_line_coverage_percent": round(overall_pct, 2),
    "covered_lines": covered_lines,
    "total_lines": total_lines,
    "files": sorted(per_file, key=lambda x: x["file"]),
}

with open("build/reports/coverage-summary.json", "w", encoding="utf-8") as out:
    json.dump(summary, out, indent=2, ensure_ascii=False)

print(f"    OllamaCompanionCore Line-Coverage: {overall_pct:.2f}% ({covered_lines}/{total_lines} Zeilen, Schwellenwert: {threshold:.1f}%)")
if overall_pct < threshold:
    print(f"FEHLER: Coverage-Gate verfehlt ({overall_pct:.2f}% < {threshold:.1f}%)!", file=sys.stderr)
    sys.exit(1)
PY

if [ -f ./scripts/generate-xcodeproj.py ]; then
    echo "==> [Stage 2] Erzeuge & validiere OllamaCompanion.xcodeproj ..."
    python3 ./scripts/generate-xcodeproj.py
fi
