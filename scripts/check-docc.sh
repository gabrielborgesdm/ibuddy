#!/usr/bin/env bash
# Builds the DocC documentation of the public modules and fails on any warning in OUR sources.
#
# Why not `--warnings-as-errors`: docc applies it to every dependency too, and MarkdownUI's own doc
# comments have warnings we can't fix. So we build normally and look only at diagnostics located in
# Packages/*/Sources.
#
# Usage: scripts/check-docc.sh [scheme ...]    (default: IBuddyPluginSDK IBuddyCore IBuddyDesignSystem)
set -uo pipefail

SCHEMES=("$@")
[[ ${#SCHEMES[@]} -gt 0 ]] || SCHEMES=(IBuddyPluginSDK IBuddyCore IBuddyDesignSystem)
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATUS=0

for scheme in "${SCHEMES[@]}"; do
  LOG="$(mktemp)"
  (cd "$ROOT/Packages/IBuddyKit" && xcodebuild docbuild -scheme "$scheme" -destination 'generic/platform=iOS' \
    -derivedDataPath "$ROOT/.docc-build" >"$LOG" 2>&1)
  if ! grep -q 'BUILD DOCUMENTATION SUCCEEDED' "$LOG"; then
    echo "✘ docc: $scheme failed to build"; tail -20 "$LOG"; STATUS=1; continue
  fi
  # Compiler deprecations aren't documentation problems: the lint and build own those, so they don't fail DocC.
  PROBLEMS="$(grep -E "^$ROOT/Packages/[^ ]*/Sources/[^ ]*: (warning|error):" "$LOG" | grep -v ": warning: .*deprecated" \
    | sort -u || true)"
  if [[ -n "$PROBLEMS" ]]; then
    echo "✘ docc: $scheme has documentation warnings"; echo "$PROBLEMS"; STATUS=1
  else
    echo "✔ docc: $scheme builds with no warnings in our sources"
  fi
  rm -f "$LOG"
done
exit $STATUS
