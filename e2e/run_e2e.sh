#!/usr/bin/env bash
# Run all Maestro E2E flows against the booted emulator.
#
# Usage:
#   ./e2e/run_e2e.sh                 # run every e2e/*.yaml
#   MAESTO_FLOWS="a.yaml b.yaml" ./e2e/run_e2e.sh   # subset
#   ./e2e/run_e2e.sh --help
#
# Requirements: maestro CLI (see e2e/README.md), a booted emulator with
# the app installed (com.lxmw.musicapp).

set -u

APP_ID="com.lxmw.musicapp"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLOWS_DIR="$SCRIPT_DIR"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

fail() { echo "ERROR: $*" >&2; exit 1; }

# --- Preflight -------------------------------------------------------------
if ! command -v maestro >/dev/null 2>&1; then
  fail "maestro not on PATH. Install it (see e2e/README.md):
  brew install mobile-dev-inc/tap/maestro
  export JAVA_HOME=\$HOME/.sdkman/candidates/java/17.0.18-amzn
  export PATH=\"\$JAVA_HOME/bin:\$HOME/.maestro/bin:\$PATH\""
fi

if ! command -v adb >/dev/null 2>&1; then
  export PATH="$HOME/Library/Android/sdk/platform-tools:$PATH"
fi
adb devices 2>/dev/null | grep -q "emulator-.*device" ||
  fail "No emulator connected. Boot the AVD (android15) first."

adb shell pm list packages 2>/dev/null | grep -q "$APP_ID" ||
  fail "App $APP_ID not installed on the emulator."

# --- Collect flows ----------------------------------------------------------
if [[ -n "${MAESTO_FLOWS:-}" ]]; then
  flows=()
  for f in $MAESTO_FLOWS; do flows+=("$FLOWS_DIR/$f"); done
else
  flows=()
  while IFS= read -r f; do flows+=("$f"); done < <(ls "$FLOWS_DIR"/*.yaml 2>/dev/null)
fi
(( ${#flows[@]} > 0 )) || fail "No flow files found in $FLOWS_DIR"

# --- Run --------------------------------------------------------------------
passed=0
failed=0
failed_names=()
for flow in "${flows[@]}"; do
  name="$(basename "$flow")"
  printf '%-40s ' "$name"
  log="/tmp/e2e_$(basename "$flow" .yaml).log"
  if maestro test "$flow" >"$log" 2>&1; then
    echo "PASS"
    # Show what ran (especially the onboarding setup flow) in the CI log.
    tail -n 20 "$log" | sed 's/^/    | /'
    passed=$((passed + 1))
  else
    log="/tmp/e2e_$(basename "$flow" .yaml).log"
    echo "FAIL  (log: $log)"
    # Print the Maestro failure so the CI job log shows why the flow failed
    # (the per-flow log otherwise stays on the runner and is lost).
    if [[ -f "$log" ]]; then
      tail -n 60 "$log" | sed 's/^/    | /'
    fi
    failed=$((failed + 1))
    failed_names+=("$name")
  fi

  # Diagnostics: what screen is visible right after the onboarding setup?
  if [[ "$name" == "00_onboarding_setup.yaml" ]]; then
    echo "--- Screen after onboarding setup ---"
    adb shell dumpsys window 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp' | head -4 || true
    adb shell dumpsys activity activities 2>/dev/null | grep -E 'topResumedActivity|mResumedActivity' | head -4 || true
    adb shell uiautomator dump /dev/tty 2>&1 \
      | grep -o 'content-desc="[^"]*"' | head -25 || true
  fi
done

# --- Summary ----------------------------------------------------------------
echo
echo "E2E summary: $passed passed, $failed failed"
(( ${#failed_names[@]} )) && printf '  failed: %s\n' "${failed_names[*]}"
(( failed == 0 ))
