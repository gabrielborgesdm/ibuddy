#!/usr/bin/env bash
# Runs the Definition of Done gates, skipping every gate whose inputs haven't changed since it last passed.
#
# Each gate lists the files it depends on. Before it runs, the script hashes their contents (tracked and untracked
# files, including uncommitted edits; ignored files such as .build/ are left out), together with the toolchain
# version. A gate that passes records that hash in .build/gate/. The next run skips the gate while the hash still
# matches, so a rerun after a small fix only repeats the gates that fix can affect. A gate is never cached when it
# fails, or when its inputs change while it runs. CI still runs its own gates on every pull request.
#
# Usage: scripts/gate.sh [options] [gate ...]
#   gate ...         run only these gates (default: every gate that runs on the Mac). `docc` means every
#                    docc:<Module> gate, and `simulator` means every iOS Simulator gate.
#   --change <id>    check spec coverage for one OpenSpec change (`check-spec-coverage.swift --change <id>`)
#   --force          ignore the cache and run every selected gate
#   --dry-run        list the gates and whether each would run or be skipped, without running anything
#   --list           list the gates and what they check
#
# Not in the default run: the iOS Simulator gates `ios-kit` and `app` (the app's tests, with the full-screen
# accessibility audits on: IBUDDY_FULL_AUDITS=1). They take most of the time, so they run by name, together as
# `scripts/gate.sh simulator`, before a release and when a change is first built (ADR 0021); a person trying the change
# on the device covers the rest.
#
# Environment:
#   IBUDDY_SIMULATOR  xcodebuild destination for the Simulator gates
#                     (default: platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3, where the iOS snapshots are recorded)
#
# Logs: .build/gate/logs/<gate>.log. Clear the cache with `rm -rf .build/gate`.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

GATE_DIR="$ROOT/.build/gate"
SIMULATOR="${IBUDDY_SIMULATOR:-platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3}"
KIT=Packages/IBuddyKit

CHANGE=""
FORCE=0
DRY_RUN=0
LIST=0
REQUESTED=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --change) CHANGE="${2:?--change needs an OpenSpec change id}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --list) LIST=1; shift ;;
    -h | --help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown option: $1 (see --help)" >&2; exit 2 ;;
    *) REQUESTED+=("$1"); shift ;;
  esac
done

# --- The gates -------------------------------------------------------------------------------------------------------

# Public IBuddyKit modules, dependencies first (a module always has fewer transitive dependencies than one that
# uses it). Each line: "<Module> <its transitive IBuddyKit dependencies...>".
# Its own scratch path keeps it from waiting on the lock of a `swift test` running in the package's .build.
docc_modules() {
  (cd "$KIT" && swift package --scratch-path "$GATE_DIR/manifest" dump-package 2>/dev/null) | jq -r '
    [.targets[] | select(.type == "regular" and .name != "IBuddyTestSupport")] as $targets
    | ($targets | map({key: .name, value: [.dependencies[] | .byName[0]? // empty]}) | from_entries) as $deps
    | def closure($n): ($deps[$n] // []) | map(select($deps[.] != null)) | . + map(closure(.)[]) | unique;
      $targets | map({name: .name, deps: closure(.name)}) | sort_by(.deps | length)[]
    | ([.name] + .deps) | join(" ")'
}

ALL_GATES=(format lint architecture permissions openspec spec-coverage kit plugins evals)
DOCC_LINES=()
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  DOCC_LINES+=("$line")
  ALL_GATES+=("docc:${line%% *}")
done < <(docc_modules)
# Run only when named, or as the `simulator` group.
OPT_IN_GATES=(ios-kit app)

describe() {
  case "$1" in
    format) echo "swift format lint" ;;
    lint) echo "swiftlint --strict" ;;
    architecture) echo "layer and import rules" ;;
    permissions) echo "plugin permissions ↔ Info.plist" ;;
    openspec) echo "openspec validate --all --strict" ;;
    spec-coverage) echo "every scenario has a tagged test${CHANGE:+ (change $CHANGE)}" ;;
    kit) echo "IBuddyKit tests on the Mac + coverage ≥ 80% on core modules" ;;
    plugins) echo "IBuddyPlugins tests on the Mac" ;;
    evals) echo "Evals runner builds and its own tests pass" ;;
    docc:*) echo "DocC for ${1#docc:}, no warnings in our sources" ;;
    ios-kit) echo "IBuddyKit-Package on the iOS Simulator (iOS snapshots)" ;;
    app) echo "app snapshot, unit and UI tests on the iOS Simulator, with the full-screen accessibility audits" ;;
  esac
}

# Sets INPUTS (git pathspecs) and TOOLING (extra text hashed with them) for a gate.
inputs_of() {
  TOOLING="$TOOLCHAIN"
  case "$1" in
    format) INPUTS=('*.swift' .swift-format) ;;
    lint) INPUTS=('*.swift' .swiftlint.yml) ;;
    architecture) INPUTS=('*.swift' scripts/check-architecture.swift) ;;
    permissions) INPUTS=(Packages/IBuddyPlugins '*.plist' '*.entitlements' IBuddy.xcodeproj scripts/check-plugin-permissions.swift) ;;
    openspec) INPUTS=(openspec) ;;
    spec-coverage) INPUTS=(openspec '*.swift' scripts/check-spec-coverage.swift); TOOLING+=" change=$CHANGE" ;;
    kit) INPUTS=("$KIT" scripts/check-coverage.sh scripts/swift-test.sh) ;;
    plugins) INPUTS=(Packages/IBuddyPlugins "$KIT" scripts/swift-test.sh) ;;
    evals) INPUTS=(Evals Packages/IBuddyPlugins "$KIT" scripts/swift-test.sh) ;;
    docc:*)
      local line module
      for line in "${DOCC_LINES[@]}"; do [[ "${line%% *}" == "${1#docc:}" ]] && break; done
      INPUTS=("$KIT/Package.swift" "$KIT/Package.resolved" scripts/check-docc.sh)
      for module in $line; do INPUTS+=("$KIT/Sources/$module"); done ;;
    ios-kit) INPUTS=("$KIT"); TOOLING+=" $SIMULATOR" ;;
    app) INPUTS=(App AppTests UITests Widgets Shared Packages IBuddy.xcodeproj Config); TOOLING+=" $SIMULATOR" ;;
  esac
}

# Runs a gate. Its output goes to the gate's log.
run_gate() {
  case "$1" in
    format)
      local dirs=(Packages scripts Evals)
      for d in App Widgets Shared AppTests UITests ShareExtension; do [[ -d "$d" ]] && dirs+=("$d"); done
      swift format lint --recursive --strict --configuration .swift-format "${dirs[@]}" ;;
    lint) swiftlint lint --strict ;;
    architecture) swift scripts/check-architecture.swift ;;
    permissions) swift scripts/check-plugin-permissions.swift ;;
    openspec) openspec validate --all --strict ;;
    spec-coverage) swift scripts/check-spec-coverage.swift ${CHANGE:+--change "$CHANGE"} ;;
    kit) scripts/check-coverage.sh 80 ;;
    plugins) scripts/swift-test.sh Packages/IBuddyPlugins ;;
    evals) scripts/swift-test.sh Evals ;;
    docc:*)
      # An incremental DocC build hides warnings, so the first DocC gate of a run starts from an empty build folder.
      # Modules run dependencies first, so each one is compiled for the first time in its own build.
      if [[ "$DOCC_CLEANED" == 0 ]]; then rm -rf "$ROOT/.docc-build"; DOCC_CLEANED=1; fi
      scripts/check-docc.sh "${1#docc:}" ;;
    ios-kit) (cd "$KIT" && xcodebuild test -scheme IBuddyKit-Package -destination "$SIMULATOR") ;;
    app)
      # Signed ad hoc: the Keychain test needs the entitlements only a signed build carries. TEST_RUNNER_ variables
      # reach the UI test runner without the prefix, and turn the full-screen audits on.
      TEST_RUNNER_IBUDDY_FULL_AUDITS=1 xcodebuild -project IBuddy.xcodeproj -scheme IBuddy -destination "$SIMULATOR" \
        CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= test ;;
  esac
}

# --- Hashing ---------------------------------------------------------------------------------------------------------

# A new Xcode or Swift reruns every gate.
TOOLCHAIN="$(xcode-select -p 2>/dev/null) $(swift --version 2>/dev/null | head -1)"

# Hash of the gate's inputs: every existing file the pathspecs match, with its content, plus TOOLING and this script.
inputs_hash() {
  local files
  files="$(git ls-files -co --exclude-standard --deduplicate -- "${INPUTS[@]}" scripts/gate.sh \
    | while IFS= read -r f; do [[ -f "$f" ]] && printf '%s\n' "$f"; done | LC_ALL=C sort)"
  {
    if [[ -n "$files" ]]; then
      paste <(printf '%s\n' "$files") <(printf '%s\n' "$files" | git hash-object --stdin-paths)
    fi
    printf '%s\n' "$TOOLING"
  } | shasum -a 256 | cut -c1-16
}

# --- Main ------------------------------------------------------------------------------------------------------------

if [[ "$LIST" == 1 ]]; then
  for gate in "${ALL_GATES[@]}" "${OPT_IN_GATES[@]}"; do printf '  %-26s %s\n' "$gate" "$(describe "$gate")"; done
  exit 0
fi

SELECTED=()
if [[ ${#REQUESTED[@]} -eq 0 ]]; then
  SELECTED=("${ALL_GATES[@]}")
else
  for want in "${REQUESTED[@]}"; do
    found=0
    for gate in "${ALL_GATES[@]}" "${OPT_IN_GATES[@]}"; do
      if [[ "$gate" == "$want" || ( "$want" == docc && "$gate" == docc:* ) ]]; then SELECTED+=("$gate"); found=1; fi
      if [[ "$want" == simulator ]] && [[ " ${OPT_IN_GATES[*]} " == *" $gate "* ]]; then SELECTED+=("$gate"); found=1; fi
    done
    [[ "$found" == 1 ]] || { echo "Unknown gate: $want. Known gates:" >&2; printf '  %s\n' "${ALL_GATES[@]}" >&2; exit 2; }
  done
fi

mkdir -p "$GATE_DIR/logs" "$GATE_DIR/passed"
DOCC_CLEANED=0
FAILED=0
SUMMARY=()

for gate in "${SELECTED[@]}"; do
  key="${gate//:/-}"
  inputs_of "$gate"
  before="$(inputs_hash)"
  stamp="$GATE_DIR/passed/$key-$before"

  if [[ "$FORCE" == 0 && -f "$stamp" ]]; then
    SUMMARY+=("$(printf '↷ %-26s skipped, unchanged since it passed %s' "$gate" "$(cat "$stamp")")")
    echo "${SUMMARY[${#SUMMARY[@]}-1]}"
    continue
  fi
  if [[ "$DRY_RUN" == 1 ]]; then
    echo "$(printf '▶ %-26s would run: %s' "$gate" "$(describe "$gate")")"
    continue
  fi

  log="$GATE_DIR/logs/$key.log"
  printf '▶ %-26s %s … ' "$gate" "$(describe "$gate")"
  start=$SECONDS
  run_gate "$gate" >"$log" 2>&1
  status=$?
  took="$((SECONDS - start))s"

  if [[ "$status" == 0 ]]; then
    note="$(grep '^✔' "$log" | tail -1)"
    after="$(inputs_hash)"
    if [[ "$after" == "$before" ]]; then
      date '+%Y-%m-%d %H:%M' >"$stamp"
      echo "passed ($took)"
      SUMMARY+=("$(printf '✔ %-26s passed in %s%s' "$gate" "$took" "${note:+  $note}")")
    else
      echo "passed ($took), but its inputs changed while it ran, so it will run again next time"
      SUMMARY+=("$(printf '✔ %-26s passed in %s (not cached: inputs changed while it ran)' "$gate" "$took")")
    fi
  else
    FAILED=1
    echo "FAILED ($took)"
    tail -25 "$log" | sed 's/^/    /'
    echo "    full log: ${log#"$ROOT"/}"
    SUMMARY+=("$(printf '✘ %-26s failed in %s, see %s' "$gate" "$took" "${log#"$ROOT"/}")")
  fi
done

[[ "$DRY_RUN" == 1 ]] && exit 0
echo
echo "Gate summary"
printf '  %s\n' "${SUMMARY[@]}"
exit "$FAILED"
