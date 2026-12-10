#!/usr/bin/env bash
# Runs `swift test` for a package. It works with full Xcode, and also with Command Line Tools only.
#
# Why: IBuddyTestSupport is a *library* that imports Swift Testing (for contract suites and the
# `.spec(...)` trait). Xcode's toolchain exposes Testing to library targets. Command Line Tools
# don't, so in that case we pass the framework search paths ourselves.
#
# Usage: scripts/swift-test.sh [package-path] [extra swift test args...]
set -euo pipefail

PACKAGE="${1:-Packages/IBuddyKit}"
shift || true

EXTRA=()
if [[ "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]]; then
  DEV=/Library/Developer/CommandLineTools/Library/Developer
  EXTRA=(-Xswiftc -F -Xswiftc "$DEV/Frameworks"
         -Xlinker -F -Xlinker "$DEV/Frameworks"
         -Xlinker -rpath -Xlinker "$DEV/Frameworks"
         -Xlinker -rpath -Xlinker "$DEV/usr/lib")
fi

# ${EXTRA[@]+…} keeps bash 3.2 (macOS default) happy with an empty array under `set -u`.
exec swift test --package-path "$PACKAGE" ${EXTRA[@]+"${EXTRA[@]}"} "$@"
