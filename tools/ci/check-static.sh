#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Static / hygiene checks that need no app or backend runtime:
#   * no obvious secrets or dev-tunnel URLs in source
#   * no real .env files in the tree (only .env.example)
#   * every asset/font declared in app/pubspec.yaml exists
#   * every app/assets/<dir>/ has a SOURCE.md (license provenance)
#   * bundled asset JSON files parse
#   * tools/ci/*.sh pass `bash -n`; workflow YAML parses (if PyYAML)
#   * workflow structure stays as intended (check_workflow.py +
#     its mutation tests): SHA-pinned actions, read-only permissions,
#     secrets only in the manual integration job, referenced paths
#     exist, pinned runner/tool versions match the repo
#
# The secrets scan prints file:line only, never the matched value.
# Exit: 0 pass, 1 a check failed, 2 python missing.
set -u
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

ci_init_report "static"
failures=0
note_fail() { failures=$((failures+1)); ci_is_true "${CI_FAIL_FAST:-}" && finish; }
finish() {
  if [ -z "${CI_ORCHESTRATED:-}" ]; then
    ci_finalize "Static CI" || exit 1
    exit 0
  fi
  [ "$failures" -eq 0 ] && exit 0 || exit 1
}

PYTHON="$(ci_find_python)" || {
  echo "FAIL [static-tooling] python3 not found (set PYTHON_BIN)." >&2
  _ci_record "static-tooling" "python discovery" "FAIL" "2" "0" "python not found"
  [ -z "${CI_ORCHESTRATED:-}" ] && ci_finalize "Static CI"
  exit 2
}

# --- secrets / tunnel scan (locations only, values redacted) -------------
secrets_scan() {
  cd "$CI_ROOT" || return 2
  local pattern='BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|trycloudflare\.com|ngrok(-free)?\.(app|io)'
  local hits
  hits="$(grep -RInE --exclude-dir=reports --exclude-dir=.venv \
      --exclude-dir=build --exclude-dir=.dart_tool --exclude-dir=__pycache__ \
      "$pattern" app/lib app/test app/docs backend/app backend/tests \
      tools site supabase .github 2>/dev/null \
    | cut -d: -f1,2 || true)"
  # The scanner's own pattern line is not a secret.
  hits="$(printf '%s\n' "$hits" | grep -v '^tools/ci/check-static\.sh:' || true)"
  if [ -n "$(printf '%s' "$hits" | tr -d '[:space:]')" ]; then
    echo "Possible secret / dev-tunnel URL at (values not shown):"
    printf '%s\n' "$hits"
    return 1
  fi
  echo "no obvious secrets or dev-tunnel URLs in scanned source"
}
ci_step static-secrets "secrets/tunnel scan (locations only)" \
  secrets_scan || note_fail

# --- real .env files -------------------------------------------------------
env_scan() {
  cd "$CI_ROOT" || return 2
  local found
  found="$(find app backend tools eval kaggle .github -type f \
      \( -name '.env' -o -name '.env.*' \) ! -name '.env.example' \
      -not -path '*/.venv/*' -not -path '*/build/*' \
      -not -path '*/.dart_tool/*' 2>/dev/null)"
  if [ -n "$found" ]; then
    echo "Real env files must not live in the repo tree:"
    printf '%s\n' "$found"
    return 1
  fi
  echo "no real .env files (only .env.example allowed)"
}
ci_step static-env "no real .env files" env_scan || note_fail

# --- pubspec assets + SOURCE.md + JSON validity (one python pass) ---------
assets_check() {
  "$PYTHON" - "$CI_ROOT" <<'PYEOF'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
app = root / "app"
problems = []

pubspec = (app / "pubspec.yaml").read_text(encoding="utf-8")
declared = re.findall(r"^\s*-\s+(assets/\S+)\s*$", pubspec, re.M)
declared += re.findall(r"^\s*asset:\s+(assets/\S+)\s*$", pubspec, re.M)
if not declared:
    problems.append("no assets declared in pubspec.yaml (parse failed?)")
for rel in declared:
    if not (app / rel).is_file():
        problems.append(f"declared asset missing: app/{rel}")
print(f"pubspec assets/fonts declared: {len(declared)}")

for d in sorted(p for p in (app / "assets").iterdir() if p.is_dir()):
    if not (d / "SOURCE.md").is_file():
        problems.append(f"missing license provenance: app/assets/{d.name}/SOURCE.md")
print("asset SOURCE.md provenance checked")

json_files = sorted((app / "assets").rglob("*.json"))
for f in json_files:
    try:
        json.loads(f.read_text(encoding="utf-8"))
    except Exception as e:  # noqa: BLE001 - report and continue
        problems.append(f"invalid JSON: {f.relative_to(root)}: {e}")
print(f"asset JSON files parsed: {len(json_files)}")

for p in problems:
    print("PROBLEM:", p)
sys.exit(1 if problems else 0)
PYEOF
}
ci_step static-assets "pubspec assets exist, SOURCE.md, JSON parses" \
  assets_check || note_fail

# --- shell syntax of the CI scripts themselves -----------------------------
shell_syntax() {
  local f rc=0
  for f in "$CI_ROOT"/tools/ci/*.sh; do
    if bash -n "$f"; then echo "ok: $f"; else echo "SYNTAX ERROR: $f"; rc=1; fi
  done
  return "$rc"
}
ci_step static-shell "bash -n tools/ci/*.sh" shell_syntax || note_fail

# --- workflow YAML parses (only if PyYAML is available) --------------------
yaml_check() {
  "$PYTHON" - "$CI_ROOT" <<'PYEOF'
import pathlib, sys
try:
    import yaml
except ImportError:
    print("PyYAML not available; YAML parse skipped")
    sys.exit(0)
root = pathlib.Path(sys.argv[1])
files = sorted((root / ".github" / "workflows").glob("*.y*ml"))
if not files:
    print("no workflow files found")
    sys.exit(0)
bad = 0
for f in files:
    try:
        yaml.safe_load(f.read_text(encoding="utf-8"))
        print("ok:", f.relative_to(root))
    except Exception as e:  # noqa: BLE001
        print("YAML ERROR:", f.relative_to(root), e)
        bad = 1
sys.exit(bad)
PYEOF
}
ci_step static-yaml "GitHub workflow YAML parses" yaml_check || note_fail

# --- workflow structure (beyond parse) + validator mutation tests ---------
# Remote CI is only trustworthy if the workflow cannot drift: unpinned
# actions, write permissions, secrets outside the manual integration
# job, or a renamed script must fail here, locally, not on the runner.
# Without PyYAML both parts skip, like static-yaml above; the remote
# static job installs PyYAML, so it is enforced there.
workflow_check() {
  cd "$CI_ROOT" && "$PYTHON" tools/ci/check_workflow.py && \
    "$PYTHON" -m unittest discover -s tools/ci -p 'test_*.py'
}
ci_step static-workflow "workflow structure + validator mutation tests" \
  workflow_check || note_fail

# --- content-pack server manifest matches catalog + assets ----------------
# Payloads under site/packs/*/ are generated (gitignored); the committed
# manifest must equal the app catalog measured against app/assets, or a
# future pack deploy would serve files the app rejects by hash.
packs_check() {
  cd "$CI_ROOT" && "$PYTHON" tools/packs/build_packs.py verify
}
ci_step static-packs "content-pack manifest = catalog + assets" \
  packs_check || note_fail

# --- pack builder + Supabase schema unit tests (stdlib unittest) ----------
# These suites existed but no CI step ran them, so a regression in the
# pack builder or the (not yet live-applied) Supabase schema contract
# could land green. Both are offline and dependency-free.
packs_tests() {
  cd "$CI_ROOT" && "$PYTHON" -m unittest discover -s tools/packs
}
ci_step static-packs-tests "content-pack builder unit tests" \
  packs_tests || note_fail

supabase_tests() {
  cd "$CI_ROOT" && "$PYTHON" -m unittest discover -s supabase/tests
}
ci_step static-supabase "Supabase schema contract tests (static)" \
  supabase_tests || note_fail

# --- static site honesty/SEO checker ---------------------------------------
# Same reason: site/tests/check_site.py guarded the SEO/honesty layer
# but nothing ran it in CI. Stdlib only, no network.
site_check() {
  cd "$CI_ROOT" && "$PYTHON" site/tests/check_site.py
}
ci_step static-site "site pages, honesty phrases, SEO metadata" \
  site_check || note_fail

finish
