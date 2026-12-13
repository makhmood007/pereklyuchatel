#!/usr/bin/env bash
# Прогоняет детектор на настоящих словарях и раскладках этого Mac.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/switcher-test.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
swiftc -O -o "$OUT/tests" \
  "$HERE/Sources/Switcher/Layouts.swift" \
  "$HERE/Sources/Switcher/Detector.swift" \
  "$HERE/Tests/main.swift" -framework AppKit -framework Carbon
"$OUT/tests"
