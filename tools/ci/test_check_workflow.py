#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Mutation tests for check_workflow.py.

Each test copies the minimal repo slice the validator reads into a
temp dir, breaks one invariant in the workflow copy, and asserts the
validator fails. The unmutated copy must pass. Stdlib unittest only
(the validator itself needs PyYAML; without it these tests skip,
matching the validator's own skip behaviour).
"""

import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

try:
    import yaml  # noqa: F401
    HAVE_YAML = True
except ImportError:
    HAVE_YAML = False

ROOT = pathlib.Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "tools" / "ci" / "check_workflow.py"

# Files the validator reads or checks for existence.
SLICE = [
    ".github/workflows/ci.yml",
    ".github/dependabot.yml",
    "app/pubspec.yaml",
    "tools/ci/check-static.sh",
    "tools/ci/check-backend.sh",
    "tools/ci/check-app.sh",
    "tools/ci/integration.sh",
    "backend/requirements.txt",
    "backend/requirements-dev.txt",
    "backend/requirements-store.txt",
    "backend/requirements-ci-constraints.txt",
]


@unittest.skipUnless(HAVE_YAML, "PyYAML not available")
class CheckWorkflowTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.tmp.name)
        for rel in SLICE:
            dest = self.root / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / rel, dest)
        self.ci = self.root / ".github" / "workflows" / "ci.yml"
        self.original = self.ci.read_text(encoding="utf-8")

    def tearDown(self):
        self.tmp.cleanup()

    def run_validator(self):
        return subprocess.run(
            [sys.executable, str(VALIDATOR), str(self.root)],
            capture_output=True, text=True, timeout=120,
        )

    def mutate(self, old, new, count=1):
        text = self.original
        self.assertIn(old, text, f"mutation anchor missing: {old!r}")
        self.ci.write_text(text.replace(old, new, count), encoding="utf-8")

    def assert_rejected(self, needle):
        proc = self.run_validator()
        self.assertNotEqual(proc.returncode, 0, proc.stdout)
        self.assertIn(needle, proc.stdout)

    def test_unmutated_workflow_passes(self):
        proc = self.run_validator()
        self.assertEqual(proc.returncode, 0, proc.stdout)

    def test_unpinned_action_rejected(self):
        self.mutate(
            "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1",
            "actions/checkout@v7",
        )
        self.assert_rejected("not pinned")

    def test_secret_in_static_job_rejected(self):
        self.mutate(
            "PYTHON_BIN: python\n        run: bash tools/ci/check-static.sh",
            "PYTHON_BIN: python\n"
            "          LEAK: ${{ secrets.SOMETHING }}\n"
            "        run: bash tools/ci/check-static.sh",
        )
        self.assert_rejected("only integration may")

    def test_pull_request_target_rejected(self):
        self.mutate("  pull_request:\n", "  pull_request_target:\n")
        self.assert_rejected("pull_request_target")

    def test_write_permissions_rejected(self):
        self.mutate("  contents: read", "  contents: write")
        self.assert_rejected("permissions must be exactly")

    def test_missing_script_path_rejected(self):
        self.mutate("tools/ci/check-backend.sh", "tools/ci/check-backend2.sh")
        self.assert_rejected("does not exist")

    def test_flutter_dart_mismatch_rejected(self):
        pubspec = self.root / "app" / "pubspec.yaml"
        pubspec.write_text(
            pubspec.read_text(encoding="utf-8").replace(
                "sdk: ^3.14.3", "sdk: ^3.15.0"),
            encoding="utf-8",
        )
        self.assert_rejected("bundles")

    def test_continue_on_error_rejected(self):
        self.mutate(
            "    timeout-minutes: 10\n",
            "    timeout-minutes: 10\n    continue-on-error: true\n",
        )
        self.assert_rejected("continue-on-error")

    def test_duplicate_key_rejected(self):
        self.mutate("name: CI\n", "name: CI\nname: CI2\n")
        self.assert_rejected("duplicate key")

    def test_integration_gate_removed_rejected(self):
        self.mutate(
            "    if: github.event_name == 'workflow_dispatch' "
            "&& inputs.integration\n",
            "",
        )
        self.assert_rejected("must stay gated")

    def test_unpinned_pyyaml_rejected(self):
        self.mutate('"pyyaml==6.0.5"', '"pyyaml"')
        self.assert_rejected("exact-pinned")

    def test_backend_install_without_constraints_rejected(self):
        self.mutate(
            "-c backend/requirements-ci-constraints.txt ", "")
        self.assert_rejected("requirements-ci-constraints")

    def test_pub_get_without_enforce_lockfile_rejected(self):
        script = self.root / "tools" / "ci" / "check-app.sh"
        script.write_text(
            script.read_text(encoding="utf-8").replace(
                "--enforce-lockfile", ""),
            encoding="utf-8",
        )
        self.assert_rejected("--enforce-lockfile")

    def test_deploy_command_rejected(self):
        self.mutate(
            "run: bash tools/ci/check-app.sh",
            "run: bash tools/ci/check-app.sh && git push origin main",
        )
        self.assert_rejected("deploy/publish/upload")


if __name__ == "__main__":
    unittest.main()
