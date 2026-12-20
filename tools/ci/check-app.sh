#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Flutter app checks: pub get (offline by default), format, analyze, test.
#
# Env knobs (all optional):
#   FLUTTER_BIN          explicit flutter binary path
#   CI_ALLOW_NETWORK=1   allow `flutter pub get` to use the network
#                        (default: --offline; nothing is downloaded)
#   CI_SKIP_PUB_GET=1    skip pub get entirely
#   CI_FORMAT_MODE       check (default, fails) | warn | off
#   CI_QUICK=1           skip format + flutter test (analyze only)
#   CI_COVERAGE=1        flutter test --coverage
#   CI_ANALYZE_FATAL=1   flutter analyze --fatal-infos --fatal-warnings
#   CI_FLUTTER_TEST_ARGS extra args appended to `flutter test`
#   CI_FAIL_FAST=1       stop at the first failing step
#
# Exit: 0 pass, 1 a check failed, 2 flutter not found / bad config.
set -u
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

ci_init_report "app"
failures=0
note_fail() { failures=$((failures+1)); ci_is_true "${CI_FAIL_FAST:-}" && finish; }
finish() {
  if [ -z "${CI_ORCHESTRATED:-}" ]; then
    ci_finalize "App CI" || exit 1
    exit 0
  fi
  [ "$failures" -eq 0 ] && exit 0 || exit 1
}

FLUTTER="$(ci_find_flutter)" || {
  echo "FAIL [app-tooling] flutter not found." >&2
  echo "  Looked at: \$FLUTTER_BIN, PATH, ~/workspace/flutter-sdk," >&2
  echo "  ~/flutter, ~/development/flutter, /opt/flutter," >&2
  echo "  app/android/local.properties. Install Flutter or set" >&2
  echo "  FLUTTER_BIN=/path/to/flutter and re-run." >&2
  _ci_record "app-tooling" "flutter discovery" "FAIL" "2" "0" "flutter not found"
  [ -z "${CI_ORCHESTRATED:-}" ] && ci_finalize "App CI"
  exit 2
}
DART="$(dirname "$FLUTTER")/dart"
echo "flutter: $FLUTTER"

cd "$CI_ROOT/app" || exit 2

ci_step app-versions "flutter/dart versions" \
  bash -c "'$FLUTTER' --version; '$DART' --version" || note_fail

if ci_is_true "${CI_SKIP_PUB_GET:-}"; then
  ci_skip app-pub-get "flutter pub get" "CI_SKIP_PUB_GET=1"
elif ci_is_true "${CI_ALLOW_NETWORK:-}"; then
  # --enforce-lockfile: CI must test the committed pubspec.lock
  # resolution, never a silently re-resolved newer one; a stale
  # lockfile fails here instead of drifting on the runner.
  ci_step app-pub-get "flutter pub get --enforce-lockfile (network allowed)" \
    "$FLUTTER" pub get --enforce-lockfile || note_fail
else
  ci_step app-pub-get "flutter pub get --offline --enforce-lockfile" \
    "$FLUTTER" pub get --offline --enforce-lockfile || {
      echo "  Hint: offline pub get failed — dependencies may not be" >&2
      echo "  in the local pub cache yet. Run once with network:" >&2
      echo "    CI_ALLOW_NETWORK=1 tools/ci/check-app.sh" >&2
      note_fail
    }
fi

format_mode="${CI_FORMAT_MODE:-check}"
if ci_is_true "${CI_QUICK:-}"; then
  ci_skip app-format "dart format check" "CI_QUICK=1"
elif [ "$format_mode" = "off" ]; then
  ci_skip app-format "dart format check" "CI_FORMAT_MODE=off"
elif [ "$format_mode" = "warn" ]; then
  ci_warn_step app-format "dart format check" \
    "$DART" format --output=none --set-exit-if-changed lib test
elif [ "$format_mode" = "check" ]; then
  ci_step app-format "dart format check" \
    "$DART" format --output=none --set-exit-if-changed lib test || {
      echo "  Hint: fix with:  (cd app && dart format lib test)" >&2
      note_fail
    }
else
  echo "FAIL: CI_FORMAT_MODE must be check|warn|off (got '$format_mode')" >&2
  _ci_record "app-format" "dart format check" "FAIL" "2" "0" "bad CI_FORMAT_MODE"
  exit 2
fi

analyze_args=()
ci_is_true "${CI_ANALYZE_FATAL:-}" && analyze_args+=(--fatal-infos --fatal-warnings)
ci_step app-analyze "flutter analyze" \
  "$FLUTTER" analyze "${analyze_args[@]}" || note_fail

if ci_is_true "${CI_QUICK:-}"; then
  ci_skip app-test "flutter test" "CI_QUICK=1"
else
  test_args=()
  # Intentional word splitting for extra args.
  # shellcheck disable=SC2206
  [ -n "${CI_FLUTTER_TEST_ARGS:-}" ] && test_args+=(${CI_FLUTTER_TEST_ARGS})
  if ci_is_true "${CI_COVERAGE:-}"; then
    # Coverage needs one run to merge; chunked runs would overwrite.
    ci_step app-test "flutter test --coverage" \
      "$FLUTTER" test --coverage "${test_args[@]}" || note_fail
  else
    # Chunked sequential runs bound peak memory and refuse a
    # truncated/compiler-killed log that exits 0 (see helper).
    ci_step app-test "flutter test (chunked)" \
      bash "$CI_SCRIPT_DIR/run-flutter-tests.sh" "$FLUTTER" \
        "${test_args[@]}" || note_fail
  fi
fi

finish
