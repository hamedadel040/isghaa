# SPDX-License-Identifier: AGPL-3.0-or-later
# Shared helpers for the local CI scripts in tools/ci/.
# Sourced by check*.sh / integration.sh — not meant to be run directly.
#
# Guarantees:
#   * No network, no uploads, no installs by default. Anything that
#     could touch the network needs an explicit opt-in env var
#     (CI_ALLOW_NETWORK=1, and integration targets — see README.md).
#   * Every step is logged to a report directory and recorded in
#     summary.tsv; a human-readable summary.md is generated at the end.
#   * Failures are loud: FAIL lines on stdout, non-zero exit code.

# Repo root = two levels above tools/ci/.
CI_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CI_ROOT="$(cd "$CI_SCRIPT_DIR/../.." && pwd)"
export CI_ROOT

ci_is_true() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|on) return 0 ;;
    *) return 1 ;;
  esac
}

# ci_init_report <name>
# Creates (or reuses, when CI_REPORT_DIR is already set by check.sh)
# the report directory for this run.
ci_init_report() {
  local name="${1:-ci}"
  if [ -z "${CI_REPORT_DIR:-}" ]; then
    local stamp
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    CI_REPORT_DIR="$CI_ROOT/tools/ci/reports/${stamp}-${name}-$$"
    export CI_REPORT_DIR
  fi
  mkdir -p "$CI_REPORT_DIR/logs"
  if [ ! -f "$CI_REPORT_DIR/summary.tsv" ]; then
    printf 'step\tlabel\tstatus\texit\tseconds\tlog\n' > "$CI_REPORT_DIR/summary.tsv"
  fi
  # Pointer to the most recent report (plain file, no symlink games).
  printf '%s\n' "$CI_REPORT_DIR" > "$CI_ROOT/tools/ci/reports/LATEST.txt" 2>/dev/null || true
  echo "== CI report dir: $CI_REPORT_DIR"
}

_ci_record() {
  # _ci_record <id> <label> <status> <exit> <seconds> <log>
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" \
    >> "$CI_REPORT_DIR/summary.tsv"
}

# ci_step <id> <label> <command...>
# Runs the command, tees output to logs/<id>.log, records PASS/FAIL.
# Returns the command's exit code. Honors CI_STEP_TIMEOUT (seconds,
# 0 = no timeout, default) when GNU timeout is available.
ci_step() {
  local id="$1" label="$2"; shift 2
  local log="$CI_REPORT_DIR/logs/${id}.log"
  echo ""
  echo "-- [$id] $label"
  echo "   \$ $*"
  local start end rc
  start="$(date +%s)"
  if [ "${CI_STEP_TIMEOUT:-0}" -gt 0 ] 2>/dev/null && command -v timeout >/dev/null 2>&1; then
    timeout --signal=TERM "${CI_STEP_TIMEOUT}s" "$@" 2>&1 | tee "$log"
  else
    "$@" 2>&1 | tee "$log"
  fi
  rc="${PIPESTATUS[0]}"
  end="$(date +%s)"
  if [ "$rc" -eq 0 ]; then
    echo "PASS [$id] $label ($((end-start))s)"
    _ci_record "$id" "$label" "PASS" "$rc" "$((end-start))" "logs/${id}.log"
  else
    echo "FAIL [$id] $label (exit $rc, $((end-start))s) — see $log" >&2
    _ci_record "$id" "$label" "FAIL" "$rc" "$((end-start))" "logs/${id}.log"
  fi
  return "$rc"
}

# ci_warn_step <id> <label> <command...>
# Like ci_step, but a failure is recorded as WARN and returns 0.
# Used only where the caller explicitly opted into warn mode.
ci_warn_step() {
  local id="$1" label="$2"; shift 2
  local log="$CI_REPORT_DIR/logs/${id}.log"
  echo ""
  echo "-- [$id] $label (warn-only)"
  echo "   \$ $*"
  local start end rc
  start="$(date +%s)"
  "$@" 2>&1 | tee "$log"
  rc="${PIPESTATUS[0]}"
  end="$(date +%s)"
  if [ "$rc" -eq 0 ]; then
    echo "PASS [$id] $label ($((end-start))s)"
    _ci_record "$id" "$label" "PASS" "$rc" "$((end-start))" "logs/${id}.log"
  else
    echo "WARN [$id] $label (exit $rc) — not failing the run; see $log" >&2
    _ci_record "$id" "$label" "WARN" "$rc" "$((end-start))" "logs/${id}.log"
  fi
  return 0
}

# ci_skip <id> <label> <reason>
ci_skip() {
  echo "SKIP [$1] $2 — $3"
  _ci_record "$1" "$2" "SKIP" "-" "0" "$3"
}

# ci_finalize <title>
# Writes summary.md from summary.tsv, prints totals.
# Returns 1 if any step FAILed, else 0.
ci_finalize() {
  local title="${1:-CI}"
  local tsv="$CI_REPORT_DIR/summary.tsv"
  local md="$CI_REPORT_DIR/summary.md"
  local counts
  counts="$(awk -F'\t' 'NR>1 {c[$3]++} END {
    printf "%d %d %d %d", c["PASS"], c["FAIL"], c["WARN"], c["SKIP"] }' "$tsv")"
  local n_pass n_fail n_warn n_skip
  read -r n_pass n_fail n_warn n_skip <<EOF
$counts
EOF
  {
    echo "# $title — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo ""
    echo "Report dir: \`$CI_REPORT_DIR\`"
    echo ""
    echo "| Step | Check | Status | Exit | Seconds | Log / note |"
    echo "|---|---|---|---|---|---|"
    awk -F'\t' 'NR>1 {
      printf "| %s | %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5, $6
    }' "$tsv"
    echo ""
    echo "**Totals: $n_pass pass, $n_fail fail, $n_warn warn, $n_skip skip.**"
    if [ "$n_fail" -gt 0 ]; then
      echo ""
      echo "Result: **FAILED** — open the failing step log(s) above."
    else
      echo ""
      echo "Result: **PASSED** (skips/warnings, if any, are listed above)."
    fi
  } > "$md"
  echo ""
  echo "== $title summary: $n_pass pass, $n_fail fail, $n_warn warn, $n_skip skip"
  echo "== Report: $md"
  [ "$n_fail" -eq 0 ]
}

# --- Tool discovery -------------------------------------------------------

# Echoes the flutter binary path, or returns 1.
# Order: $FLUTTER_BIN, PATH, known local SDK locations,
# app/android/local.properties (flutter.sdk=...).
ci_find_flutter() {
  if [ -n "${FLUTTER_BIN:-}" ]; then
    if [ -x "$FLUTTER_BIN" ]; then echo "$FLUTTER_BIN"; return 0; fi
    if command -v "$FLUTTER_BIN" >/dev/null 2>&1; then
      command -v "$FLUTTER_BIN"; return 0
    fi
  fi
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter; return 0
  fi
  local cand
  for cand in \
    "$HOME/workspace/flutter-sdk/bin/flutter" \
    "$HOME/flutter/bin/flutter" \
    "$HOME/development/flutter/bin/flutter" \
    "/opt/flutter/bin/flutter"; do
    if [ -x "$cand" ]; then echo "$cand"; return 0; fi
  done
  local props="$CI_ROOT/app/android/local.properties"
  if [ -f "$props" ]; then
    local sdk
    sdk="$(sed -n 's/^flutter\.sdk=//p' "$props" | head -n1)"
    if [ -n "$sdk" ] && [ -x "$sdk/bin/flutter" ]; then
      echo "$sdk/bin/flutter"; return 0
    fi
  fi
  return 1
}

# Echoes the python binary path, or returns 1.
# Order: $PYTHON_BIN, backend/.venv, python3 on PATH.
ci_find_python() {
  if [ -n "${PYTHON_BIN:-}" ]; then
    if [ -x "$PYTHON_BIN" ]; then echo "$PYTHON_BIN"; return 0; fi
    if command -v "$PYTHON_BIN" >/dev/null 2>&1; then
      command -v "$PYTHON_BIN"; return 0
    fi
  fi
  if [ -x "$CI_ROOT/backend/.venv/bin/python" ]; then
    echo "$CI_ROOT/backend/.venv/bin/python"; return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    command -v python3; return 0
  fi
  return 1
}
