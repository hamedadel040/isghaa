# SPDX-License-Identifier: AGPL-3.0-or-later
"""CI dependency declaration guard.

Defect pinned: test_alerts.py imported ``yaml`` at module level
while PyYAML was declared in neither requirements-dev.txt nor
requirements-ci-constraints.txt. The dev venv happened to have
PyYAML installed for other work, so the suite passed locally; a
fresh GitHub runner (installing only requirements-dev.txt under
the CI constraints) died at pytest collection with
ModuleNotFoundError: yaml, failing the whole Backend job before
any test ran.

Contract: every unconditional top-level third-party import in the
pytest suites CI runs (backend/tests, eval/tests, kaggle/tests)
must be declared in requirements.txt / requirements-dev.txt (the
files the backend CI job installs) or pinned in
requirements-ci-constraints.txt (transitive deps CI resolves).
Lazy imports and pytest.importorskip guards are exempt by
construction: only module-body import statements are scanned.

Second defect, same class: kaggle/tests exercise
muaalem_api_tunnel.decode_audio, which imports numpy lazily on
every decode path. numpy lived only in requirements-model.txt,
so 13 kaggle tests failed on a fresh runner while the dev venv
(model stack installed) passed. The extra-suite modules those
tests import are therefore scanned at any import level, with a
documented allowlist for the model-load path the fake engine in
tests never calls.
"""
import ast
import re
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parent.parent
ROOT = BACKEND.parent

# Import name -> distribution name where they differ.
_MODULE_TO_DIST = {"yaml": "pyyaml"}
# Modules provided by this repo itself, not by pip.
_LOCAL_MODULES = {
    "app", "tests", "conftest", "score", "validate_dataset",
    "muaalem_api_tunnel",
}


def _declared_distributions() -> set[str]:
    declared = set()
    for name in ("requirements.txt", "requirements-dev.txt",
                 "requirements-ci-constraints.txt"):
        for line in (BACKEND / name).read_text(
                encoding="utf-8").splitlines():
            line = line.split("#", 1)[0].strip()
            match = re.match(r"([A-Za-z0-9_.-]+)", line)
            if match and not line.startswith("-"):
                declared.add(
                    match.group(1).lower().replace("_", "-"))
    return declared


def _top_level_third_party_imports() -> dict[str, list[str]]:
    found: dict[str, list[str]] = {}
    for suite in ("backend/tests", "eval/tests", "kaggle/tests"):
        for path in sorted((ROOT / suite).glob("*.py")):
            tree = ast.parse(path.read_text(encoding="utf-8"))
            for node in tree.body:  # module level only: unconditional
                names = []
                if isinstance(node, ast.Import):
                    names = [alias.name for alias in node.names]
                elif (isinstance(node, ast.ImportFrom)
                        and node.level == 0 and node.module):
                    names = [node.module]
                for name in names:
                    top = name.split(".")[0]
                    if (top in sys.stdlib_module_names
                            or top in _LOCAL_MODULES):
                        continue
                    dist = _MODULE_TO_DIST.get(top, top)
                    found.setdefault(dist, []).append(
                        f"{suite}/{path.name}:{node.lineno}")
    return found


def test_test_suite_imports_are_declared_for_ci():
    declared = _declared_distributions()
    undeclared = {
        dist: sites
        for dist, sites in _top_level_third_party_imports().items()
        if dist.lower().replace("_", "-") not in declared
    }
    assert not undeclared, (
        "top-level test imports missing from requirements-dev.txt / "
        f"requirements-ci-constraints.txt: {undeclared} — a fresh CI "
        "runner would fail at collection even though a dev venv "
        "with extra packages installed passes locally")


# Modules the eval/kaggle suites import and exercise with a fake
# engine. Their lazy imports count: decode_audio's numpy is on
# the exercised path. The model-load imports are allowlisted
# because tests inject a fake engine and never load weights;
# they belong to requirements-model.txt, not CI.
_EXTRA_SUITE_MODULES = (
    "kaggle/muaalem_api_tunnel.py",
    "eval/score.py",
    "eval/validate_dataset.py",
)
_MODEL_ONLY_IMPORTS = {"torch", "transformers", "quran_muaalem",
                       "quran_transcript"}


def test_extra_suite_module_imports_are_declared_for_ci():
    declared = _declared_distributions()
    undeclared = {}
    for rel in _EXTRA_SUITE_MODULES:
        tree = ast.parse((ROOT / rel).read_text(encoding="utf-8"))
        for node in ast.walk(tree):
            names = []
            if isinstance(node, ast.Import):
                names = [alias.name for alias in node.names]
            elif (isinstance(node, ast.ImportFrom)
                    and node.level == 0 and node.module):
                names = [node.module]
            for name in names:
                top = name.split(".")[0]
                if (top in sys.stdlib_module_names
                        or top in _LOCAL_MODULES
                        or top in _MODEL_ONLY_IMPORTS):
                    continue
                dist = _MODULE_TO_DIST.get(top, top)
                if dist.lower().replace("_", "-") not in declared:
                    undeclared.setdefault(dist, []).append(
                        f"{rel}:{node.lineno}")
    assert not undeclared, (
        "imports in eval/kaggle modules exercised by CI tests are "
        f"missing from requirements-dev.txt: {undeclared}")
