#!/usr/bin/env bash
#
# test.sh — compile the detection core together with scripts/tests/main.swift
# and run it. Prints every check; exits non-zero if any check fails.
#
#   ./scripts/test.sh            # all checks
#   ./scripts/test.sh --quiet    # only failures + summary
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${HERE}/Sources/AutoSwitcher"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/autoswitcher-tests.XXXXXX")"
trap 'rm -rf "${OUT}"' EXIT

swiftc -O -o "$OUT/detector_tests" \
    "$SRC"/Core/*.swift "$SRC"/Models/*.swift \
    "$SRC"/Views/*.swift "$SRC"/Permissions/*.swift \
    "$SRC/Diagnostics.swift" "$HERE/scripts/tests/main.swift"

if [[ "${1:-}" == "--quiet" ]]; then quiet=true; shift; else quiet=false; fi
status=0
"${OUT}/detector_tests" "$@" > "${OUT}/report.txt" 2>/dev/null || status=$?

if $quiet; then
    grep -E "FAIL|got:|PASSED" "${OUT}/report.txt" || true
else
    cat "${OUT}/report.txt"
fi
exit "${status}"
