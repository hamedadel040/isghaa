#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Backend checks: python compile, import sanity, pytest suites
# (backend/tests, plus eval/tests and kaggle/tests unit suites).
#
# Nothing is installed and nothing touches the network by default.
# Installing dev deps requires BOTH opt-ins:
#   CI_ALLOW_NETWORK=1 CI_INSTALL_DEPS=1 tools/ci/check-backend.sh
# (equivalent to: backend/.venv/bin/pip install -r backend/requirements-dev.txt)
#
# Env knobs (all optional):
#   PYTHON_BIN           explicit python binary path
#   CI_SKIP_EXTRA_PY=1   skip eval/tests + kaggle/tests
#   CI_PYTEST_ARGS       extra args appended to every pytest run
#   CI_FAIL_FAST=1       stop at the first failing step
#
# Exit: 0 pass, 1 a check failed, 2 python/pytest missing or bad config.
set -u
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

ci_init_report "backend"
failures=0
note_fail() { failures=$((failures+1)); ci_is_true "${CI_FAIL_FAST:-}" && finish; }
finish() {
  if [ -z "${CI_ORCHESTRATED:-}" ]; then
    ci_finalize "Backend CI" || exit 1
    exit 0
  fi
  [ "$failures" -eq 0 ] && exit 0 || exit 1
}

PYTHON="$(ci_find_python)" || {
  echo "FAIL [backend-tooling] python3 not found (set PYTHON_BIN)." >&2
  _ci_record "backend-tooling" "python discovery" "FAIL" "2" "0" "python not found"
  [ -z "${CI_ORCHESTRATED:-}" ] && ci_finalize "Backend CI"
  exit 2
}
echo "python: $PYTHON"

ci_step backend-versions "python/pytest versions" \
  bash -c "'$PYTHON' --version; '$PYTHON' -m pytest --version" || {
    echo "  Hint: pytest missing in this python. Create the venv once:" >&2
    echo "    cd backend && python3 -m venv .venv" >&2
    echo "    .venv/bin/pip install -r requirements-dev.txt" >&2
    echo "  or opt in: CI_ALLOW_NETWORK=1 CI_INSTALL_DEPS=1 $0" >&2
    if ci_is_true "${CI_ALLOW_NETWORK:-}" && ci_is_true "${CI_INSTALL_DEPS:-}"; then
      : # handled by the install step below
    else
      note_fail
      finish
    fi
  }

if ci_is_true "${CI_ALLOW_NETWORK:-}" && ci_is_true "${CI_INSTALL_DEPS:-}"; then
  ci_step backend-install "pip install -r requirements-dev.txt (opt-in, CI constraints)" \
    "$PYTHON" -m pip install \
      -c "$CI_ROOT/backend/requirements-ci-constraints.txt" \
      -r "$CI_ROOT/backend/requirements-dev.txt" || note_fail
else
  ci_skip backend-install "pip install dev deps" \
    "default: no installs (opt in with CI_ALLOW_NETWORK=1 CI_INSTALL_DEPS=1)"
fi

ci_step backend-compile "compileall backend+eval+kaggle python" \
  "$PYTHON" -m compileall -q \
    "$CI_ROOT/backend/app" "$CI_ROOT/backend/tests" \
    "$CI_ROOT/backend/scripts" "$CI_ROOT/eval" "$CI_ROOT/kaggle" \
  || note_fail

ci_step backend-imports "import fastapi/httpx/app.main" \
  bash -c "cd '$CI_ROOT/backend' && '$PYTHON' -c \
    'import fastapi, httpx; from app.main import create_app; print(\"imports ok\")'" \
  || note_fail

# Intentional word splitting for extra args.
# shellcheck disable=SC2206
pytest_extra=(${CI_PYTEST_ARGS:-})

ci_step backend-pytest "pytest backend/tests" \
  bash -c "cd '$CI_ROOT/backend' && '$PYTHON' -m pytest -q -p no:cacheprovider \
    --junitxml='$CI_REPORT_DIR/backend-junit.xml' ${pytest_extra[*]}" \
  || note_fail

if ci_is_true "${CI_SKIP_EXTRA_PY:-}"; then
  ci_skip backend-pytest-extra "pytest eval/tests + kaggle/tests" "CI_SKIP_EXTRA_PY=1"
else
  ci_step backend-pytest-extra "pytest eval/tests + kaggle/tests" \
    bash -c "cd '$CI_ROOT' && '$PYTHON' -m pytest -q -p no:cacheprovider \
      --junitxml='$CI_REPORT_DIR/extra-py-junit.xml' \
      eval/tests kaggle/tests ${pytest_extra[*]}" \
    || note_fail
fi

finish
