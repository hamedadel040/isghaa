#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Structural validation of .github/ YAML (workflows + dependabot).

The static CI suite already proves the workflow YAML *parses*; this
check proves it still means what the project intends, so a careless
edit cannot silently turn remote CI into something else:

  * triggers stay push(main) + pull_request + manual dispatch only
    (never pull_request_target / workflow_run, which run with secrets
    in reach of untrusted code);
  * top-level permissions stay exactly ``contents: read``;
  * every action stays pinned to a full commit SHA with a version
    comment, from the small allowlist this repo uses;
  * ``secrets.*`` is referenced only by the manual integration job,
    which stays gated on workflow_dispatch + the opt-in input;
  * every repo path a step references (scripts, requirements,
    cache-dependency-path) exists, so a rename fails here, locally,
    instead of on the runner;
  * runner image and tool versions stay pinned and consistent with
    the repo (Python 3.12; Flutter/Dart pair matching
    app/pubspec.yaml's SDK constraint);
  * no step masks failure (continue-on-error / ``|| true`` outside
    the summary step) and nothing deploys, publishes, or uploads;
  * duplicate YAML keys and tab indentation are rejected (PyYAML
    would otherwise silently keep the last duplicate);
  * every ``run:`` block passes ``bash -n``.

Needs PyYAML (the static job installs it; locally the backend venv
or a system python usually has it). Without PyYAML it prints a skip
note and exits 0, matching check-static.sh's YAML step — the remote
static job always has it, so the check is enforced where it counts.

Usage: python3 tools/ci/check_workflow.py [repo-root]
Exit: 0 ok/skip, 1 a problem was found.
"""

import pathlib
import re
import subprocess
import sys
import tempfile

try:
    import yaml
except ImportError:
    print("PyYAML not available; workflow structure check skipped")
    sys.exit(0)

ROOT = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else (
    pathlib.Path(__file__).resolve().parents[2]
)

problems = []


def problem(msg):
    problems.append(msg)
    print("PROBLEM:", msg)


class UniqueKeyLoader(yaml.SafeLoader):
    """SafeLoader that rejects duplicate mapping keys."""


def _construct_mapping(loader, node, deep=False):
    seen = set()
    for key_node, _ in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in seen:
            raise ValueError(
                f"duplicate key {key!r} at line {key_node.start_mark.line + 1}"
            )
        seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep=deep)


UniqueKeyLoader.add_constructor(
    yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _construct_mapping
)


def load_yaml(path):
    text = path.read_text(encoding="utf-8")
    if "\t" in text:
        problem(f"{path.relative_to(ROOT)}: tab character (invalid YAML indent)")
    try:
        return yaml.load(text, Loader=UniqueKeyLoader), text
    except Exception as e:  # noqa: BLE001 - report and continue
        problem(f"{path.relative_to(ROOT)}: YAML error: {e}")
        return None, text


# --- every .github YAML file parses ---------------------------------------
github_dir = ROOT / ".github"
yaml_files = sorted(
    p for p in github_dir.rglob("*") if p.suffix in (".yml", ".yaml")
)
if not yaml_files:
    problem("no YAML files under .github/")
parsed = {}
for f in yaml_files:
    data, text = load_yaml(f)
    parsed[f] = (data, text)
    if data is not None:
        print("ok:", f.relative_to(ROOT))

# --- dependabot keeps proposing action updates ----------------------------
dep_path = github_dir / "dependabot.yml"
dep, _ = parsed.get(dep_path, (None, ""))
if isinstance(dep, dict):
    updates = dep.get("updates") or []
    ecosystems = [u.get("package-ecosystem") for u in updates if isinstance(u, dict)]
    if "github-actions" not in ecosystems:
        problem("dependabot.yml: no github-actions update entry "
                "(SHA pins would go stale silently)")

# --- the CI workflow -------------------------------------------------------
wf_path = github_dir / "workflows" / "ci.yml"
wf, wf_text = parsed.get(wf_path, (None, ""))
if not isinstance(wf, dict):
    problem(".github/workflows/ci.yml missing or not a mapping")
    print(f"\n{len(problems)} problem(s)")
    sys.exit(1)

# PyYAML (YAML 1.1) reads the `on:` key as boolean True; GitHub reads
# it as the trigger map. Accept either spelling of the key.
triggers = wf.get("on", wf.get(True))
if not isinstance(triggers, dict):
    problem("ci.yml: triggers (`on:`) missing or not a mapping")
    triggers = {}
for forbidden in ("pull_request_target", "workflow_run"):
    if forbidden in triggers:
        problem(f"ci.yml: trigger {forbidden!r} must never be used "
                "(runs with secrets near untrusted code)")
push = triggers.get("push") or {}
if push.get("branches") != ["main"]:
    problem(f"ci.yml: push trigger must be branches [main], got {push!r}")
if "pull_request" not in triggers:
    problem("ci.yml: pull_request trigger missing")
dispatch = triggers.get("workflow_dispatch") or {}
integration_input = ((dispatch.get("inputs") or {}).get("integration") or {})
if integration_input.get("type") != "boolean" or \
        integration_input.get("default") is not False:
    problem("ci.yml: workflow_dispatch integration input must be "
            "boolean default false (opt-in only)")

if wf.get("permissions") != {"contents": "read"}:
    problem(f"ci.yml: permissions must be exactly contents: read, "
            f"got {wf.get('permissions')!r}")
if not wf.get("concurrency"):
    problem("ci.yml: concurrency block missing")
if (wf.get("env") or {}).get("CI_ALLOW_NETWORK") != "1":
    problem("ci.yml: env CI_ALLOW_NETWORK must be \"1\" on runners "
            "(pub get / pip need the network there)")

ALLOWED_ACTIONS = {
    "actions/checkout",
    "actions/setup-python",
    "subosito/flutter-action",
}
# Flutter release -> bundled Dart, for the versions this repo pins.
# pubspec.yaml's SDK constraint must match the Dart side, so bumping
# one without the other fails here instead of on the runner.
FLUTTER_DART = {"3.50.3": "3.14.3"}
EXPECTED_JOBS = {
    "static": "tools/ci/check-static.sh",
    "backend": "tools/ci/check-backend.sh",
    "app": "tools/ci/check-app.sh",
    "integration": "tools/ci/integration.sh",
}
EXPECTED_SECRETS = {
    "ISGHAA_IT_BACKEND_URL",
    "ISGHAA_IT_API_TOKEN",
    "ISGHAA_IT_REDIS_URL",
    "ISGHAA_IT_POSTGRES_DSN",
}
FORBIDDEN_RUN = re.compile(
    r"\b(curl|wget|scp|rsync)\b|git\s+push|pip\s+upload|twine|"
    r"npm\s+publish|flutter\s+pub\s+publish|docker\s+push|"
    r"gh\s+release|vercel|supabase\s+(db\s+push|functions\s+deploy)"
)
SHA_PIN = re.compile(r"^([\w.-]+/[\w.-]+)@([0-9a-f]{40})$")
VERSION_COMMENT = re.compile(
    r"uses:\s*([\w.-]+/[\w.-]+)@[0-9a-f]{40}\s+#\s*v\d+\.\d+\.\d+"
)

commented = {m.group(1) for m in VERSION_COMMENT.finditer(wf_text)}

jobs = wf.get("jobs") or {}
if set(jobs) != set(EXPECTED_JOBS):
    problem(f"ci.yml: jobs must be {sorted(EXPECTED_JOBS)}, "
            f"got {sorted(jobs)}")

pubspec = (ROOT / "app" / "pubspec.yaml").read_text(encoding="utf-8")
sdk_match = re.search(r"^\s*sdk:\s*\^?([\d.]+)\s*$", pubspec, re.M)
pubspec_dart = sdk_match.group(1) if sdk_match else None

for job_id, script in EXPECTED_JOBS.items():
    job = jobs.get(job_id)
    if not isinstance(job, dict):
        continue
    if job.get("runs-on") != "ubuntu-24.04":
        problem(f"job {job_id}: runs-on must be pinned ubuntu-24.04, "
                f"got {job.get('runs-on')!r}")
    timeout = job.get("timeout-minutes")
    if not isinstance(timeout, int) or not 0 < timeout <= 60:
        problem(f"job {job_id}: timeout-minutes must be 1..60, "
                f"got {timeout!r}")
    if "continue-on-error" in job:
        problem(f"job {job_id}: continue-on-error would mask failures")
    if job_id == "integration":
        gate = str(job.get("if", ""))
        if "workflow_dispatch" not in gate or "inputs.integration" not in gate:
            problem("job integration: must stay gated on "
                    "workflow_dispatch + inputs.integration")
    elif "if" in job:
        problem(f"job {job_id}: unexpected job-level if {job['if']!r} "
                "(only integration is conditional)")

    steps = job.get("steps") or []
    if not steps:
        problem(f"job {job_id}: no steps")
        continue
    first_uses = str(steps[0].get("uses", ""))
    if not first_uses.startswith("actions/checkout@"):
        problem(f"job {job_id}: first step must be actions/checkout")
    if (steps[0].get("with") or {}).get("persist-credentials") is not False:
        problem(f"job {job_id}: checkout must set persist-credentials: false")

    ran_script = False
    has_summary = False
    for step in steps:
        if not isinstance(step, dict):
            problem(f"job {job_id}: step is not a mapping: {step!r}")
            continue
        name = step.get("name", "<unnamed>")
        if "continue-on-error" in step:
            problem(f"job {job_id} step {name}: continue-on-error "
                    "would mask failures")
        uses = step.get("uses")
        if uses:
            m = SHA_PIN.match(str(uses))
            if not m:
                problem(f"job {job_id} step {name}: action not pinned "
                        f"to a full commit SHA: {uses!r}")
            else:
                action = m.group(1)
                if action not in ALLOWED_ACTIONS:
                    problem(f"job {job_id} step {name}: action {action!r} "
                            "not in the allowlist (review it first)")
                if action not in commented:
                    problem(f"job {job_id} step {name}: {action} pin "
                            "needs a trailing '# vX.Y.Z' version comment")
            with_ = step.get("with") or {}
            if str(uses).startswith("actions/setup-python@"):
                if str(with_.get("python-version")) != "3.12":
                    problem(f"job {job_id}: python-version must be 3.12, "
                            f"got {with_.get('python-version')!r}")
                for dep_file in str(
                        with_.get("cache-dependency-path", "")).split():
                    if not (ROOT / dep_file).is_file():
                        problem(f"job {job_id}: cache-dependency-path "
                                f"missing file: {dep_file}")
            if str(uses).startswith("subosito/flutter-action@"):
                flutter_v = str(with_.get("flutter-version", ""))
                if with_.get("channel") != "stable":
                    problem(f"job {job_id}: flutter channel must be stable")
                dart_v = FLUTTER_DART.get(flutter_v)
                if dart_v is None:
                    problem(f"job {job_id}: flutter-version {flutter_v!r} "
                            "not in the known Flutter/Dart table in "
                            "check_workflow.py (update both together)")
                elif pubspec_dart and dart_v != pubspec_dart:
                    problem(f"job {job_id}: Flutter {flutter_v} bundles "
                            f"Dart {dart_v} but app/pubspec.yaml requires "
                            f"^{pubspec_dart}")
        run = step.get("run")
        if run:
            run = str(run)
            if script in run:
                ran_script = True
            if name == "Summary" and step.get("if") == "always()":
                has_summary = True
            elif "|| true" in run:
                problem(f"job {job_id} step {name}: '|| true' masks "
                        "failure outside the Summary step")
            if FORBIDDEN_RUN.search(run):
                problem(f"job {job_id} step {name}: run command looks "
                        f"like deploy/publish/upload: {run.strip()[:80]!r}")
            # Only committed inputs: CI scripts + requirements files.
            # (tools/ci/reports/* is generated output, absent in a
            # fresh checkout, and must not be required to exist.)
            for ref in re.findall(
                    r"tools/ci/[\w.-]+\.sh|backend/requirements[\w.-]*\.txt",
                    run):
                if not (ROOT / ref).is_file():
                    problem(f"job {job_id} step {name}: referenced path "
                            f"does not exist: {ref}")
            if "pip install" in run and "pyyaml" in run.lower() and \
                    not re.search(r"pyyaml==\d+\.\d+\.\d+", run.lower()):
                problem(f"job {job_id} step {name}: PyYAML install must "
                        "be exact-pinned (pyyaml==X.Y.Z)")
            # Backend deps must resolve through the exact-pinned CI
            # constraints, not the >= floors alone (untested newer
            # releases on a fresh runner would drift from local).
            if job_id == "backend" and "pip install" in run and \
                    "-c backend/requirements-ci-constraints.txt" not in run:
                problem(f"job {job_id} step {name}: pip install must "
                        "use -c backend/requirements-ci-constraints.txt")
            # Expressions must balance; bash -n the rest. GitHub
            # expressions are not shell, so blank them out first.
            if run.count("${{") != run.count("}}"):
                problem(f"job {job_id} step {name}: unbalanced "
                        "${{ }} expression")
            shell = re.sub(r"\$\{\{.*?\}\}", "EXPR", run, flags=re.S)
            with tempfile.NamedTemporaryFile(
                    "w", suffix=".sh", delete=False) as tmp:
                tmp.write(shell)
                tmp_path = tmp.name
            try:
                proc = subprocess.run(
                    ["bash", "-n", tmp_path],
                    capture_output=True, text=True, timeout=30,
                )
                if proc.returncode != 0:
                    problem(f"job {job_id} step {name}: bash -n failed: "
                            f"{proc.stderr.strip()[:200]}")
            finally:
                pathlib.Path(tmp_path).unlink(missing_ok=True)
        # Secrets: only the integration job, only the expected names.
        blob = yaml.safe_dump(step)
        for secret in re.findall(r"secrets\.([A-Za-z0-9_]+)", blob):
            if job_id != "integration":
                problem(f"job {job_id} step {name}: references "
                        f"secrets.{secret} (only integration may)")
            elif secret not in EXPECTED_SECRETS:
                problem(f"job integration step {name}: unexpected "
                        f"secret {secret!r}")
    if not ran_script:
        problem(f"job {job_id}: never runs {script}")
    if not has_summary:
        problem(f"job {job_id}: missing 'Summary' step with if: always()")

# The app suite must enforce the committed pubspec.lock on every
# pub get, so remote CI tests the locally verified resolution.
app_script = ROOT / "tools" / "ci" / "check-app.sh"
if app_script.is_file() and \
        "--enforce-lockfile" not in app_script.read_text(encoding="utf-8"):
    problem("tools/ci/check-app.sh: flutter pub get must use "
            "--enforce-lockfile (committed pubspec.lock only)")

print(f"\nworkflow structure: {len(problems)} problem(s)")
sys.exit(1 if problems else 0)
