#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Local CI entry point for Isghaa (app + backend + static hygiene).
#
#   tools/ci/check.sh              # everything except integration
#   tools/ci/check.sh --quick      # analyze + backend pytest + static
#   tools/ci/check.sh --app        # only Flutter app checks
#   tools/ci/check.sh --backend    # only backend checks
#   tools/ci/check.sh --static     # only static/hygiene checks
#   tools/ci/check.sh --integration  # + opt-in integration (needs
#                                  #   ISGHAA_IT_* vars, see integration.sh)
#   tools/ci/check.sh --fail-fast  # stop at first failing suite
#   tools/ci/check.sh --list       # print suites and exit
#
# Defaults are safe: no network, no installs, no uploads, no spend.
# `flutter pub get` runs --offline unless CI_ALLOW_NETWORK=1.
# Integration NEVER runs unless --integration or CI_INTEGRATION=1,
# and even then each target needs its own ISGHAA_IT_* variable.
#
# Report: tools/ci/reports/<timestamp>-all-<pid>/summary.md
#         (+ summary.tsv, logs/*.log, junit XML). Override the
#         location with CI_REPORT_DIR=/some/dir.
# Exit: 0 all pass, 1 a suite failed, 2 usage/config error.
set -u
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

run_app=0 run_backend=0 run_static=0 run_integration=0 any_suite=0
for arg in "$@"; do
  case "$arg" in
    --app)         run_app=1; any_suite=1 ;;
    --backend)     run_backend=1; any_suite=1 ;;
    --static)      run_static=1; any_suite=1 ;;
    --integration) run_integration=1; any_suite=1 ;;
    --all)         run_app=1; run_backend=1; run_static=1; any_suite=1 ;;
    --quick)       export CI_QUICK=1 ;;
    --fail-fast)   export CI_FAIL_FAST=1 ;;
    --list)
      echo "Suites: static (check-static.sh), backend (check-backend.sh),"
      echo "        app (check-app.sh), integration (integration.sh, opt-in only)"
      echo "Default (no suite flags): static + backend + app."
      exit 0 ;;
    -h|--help)
      sed -n '3,30p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *)
      echo "FAIL: unknown argument '$arg' (try --help)" >&2
      exit 2 ;;
  esac
done

if [ "$any_suite" -eq 0 ]; then
  run_static=1; run_backend=1; run_app=1
fi
# Integration also turns on via env, but never by default.
ci_is_true "${CI_INTEGRATION:-}" && run_integration=1

ci_init_report "all"
export CI_ORCHESTRATED=1

failures=0
run_suite() {
  local name="$1" script="$2"
  echo ""
  echo "================ suite: $name ($script) ================"
  if bash "$CI_SCRIPT_DIR/$script"; then
    echo "== suite $name: PASS"
  else
    local rc=$?
    echo "== suite $name: FAIL (exit $rc)" >&2
    failures=$((failures+1))
    if ci_is_true "${CI_FAIL_FAST:-}"; then
      ci_finalize "Local CI (fail-fast)" || true
      exit 1
    fi
  fi
}

[ "$run_static" -eq 1 ]  && run_suite static  check-static.sh
[ "$run_backend" -eq 1 ] && run_suite backend check-backend.sh
[ "$run_app" -eq 1 ]     && run_suite app     check-app.sh

if [ "$run_integration" -eq 1 ]; then
  run_suite integration integration.sh
else
  ci_skip integration "integration checks" \
    "not requested (use --integration + ISGHAA_IT_* vars)"
fi

if ci_finalize "Local CI"; then
  echo "LOCAL CI: PASSED"
  exit 0
else
  echo "LOCAL CI: FAILED ($failures suite(s) failed) — see $CI_REPORT_DIR/summary.md" >&2
  exit 1
fi
