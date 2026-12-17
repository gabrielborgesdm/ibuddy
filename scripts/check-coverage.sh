#!/usr/bin/env bash
# Coverage gate: at least MIN% line coverage across the core modules (Core, PluginSDK, Agent, Services).
# UI and app targets are covered by snapshot and UI tests instead (see docs/TESTING.md).
#
# Usage: scripts/check-coverage.sh [min-percent]    (default 80; requires jq)
set -euo pipefail

MIN="${1:-80}"
PACKAGE=Packages/IBuddyKit
GATED='/Sources/(IBuddyCore|IBuddyPluginSDK|IBuddyAgent|IBuddyServices)/'

# Test output goes to stderr, so a failing test is visible in the log and stdout stays the gate's verdict.
scripts/swift-test.sh "$PACKAGE" --enable-code-coverage --quiet >&2
JSON="$(swift test --package-path "$PACKAGE" --show-codecov-path)"

read -r COVERED TOTAL < <(jq -r --arg re "$GATED" '
  [.data[0].files[] | select(.filename | test($re)) | .summary.lines]
  | "\(map(.covered) | add // 0) \(map(.count) | add // 0)"' "$JSON")

if [[ "$TOTAL" -eq 0 ]]; then
  echo "✔ coverage: no executable lines in gated modules yet"
  exit 0
fi

PERCENT=$(( COVERED * 100 / TOTAL ))
if (( PERCENT < MIN )); then
  echo "✘ coverage: ${PERCENT}% (${COVERED}/${TOTAL} lines) in core modules, below the ${MIN}% gate"
  exit 1
fi
echo "✔ coverage: ${PERCENT}% (${COVERED}/${TOTAL} lines) in core modules (gate ${MIN}%)"
