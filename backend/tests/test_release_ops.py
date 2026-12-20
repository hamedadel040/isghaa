# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local release snapshot / rollback / health layer (scripts/release_ops.py).

Contract: snapshots carry a SHA-256 manifest and never copy secrets,
env files, venvs, caches or audio; verification catches tampering,
loss and extras; restore (rollback) is dry-run by default, refuses a
tampered snapshot, and keeps the replaced tree; prune never drops the
last snapshot; the health gate fails closed on a fake model in
production mode, a down store, a shared token, disabled warmup, or a
malformed payload. Nothing here deploys or touches the network except
a loopback stub server.
"""
import importlib.util
import json
import os
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import pytest

BACKEND = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location(
    "release_ops", BACKEND / "scripts" / "release_ops.py")
ops = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ops)


def make_tree(root: Path, version="v1") -> Path:
    (root / "app").mkdir(parents=True)
    (root / "app" / "main.py").write_text(f"# {version}\n")
    (root / ".env.example").write_text("ISGHAA_MODEL_BACKEND=fake\n")
    (root / "requirements.txt").write_text("fastapi\n")
    return root


def test_snapshot_verify_roundtrip_and_exclusions(tmp_path):
    src = make_tree(tmp_path / "src")
    (src / ".env").write_text("ISGHAA_DEVICE_TOKEN_SECRET=do-not-copy\n")
    (src / "deploy.key").write_text("do-not-copy\n")
    (src / ".venv" / "lib").mkdir(parents=True)
    (src / ".venv" / "lib" / "x.py").write_text("x\n")
    (src / "sample.wav").write_bytes(b"RIFF")
    (src / ".pip-tmp").mkdir()
    (src / ".pip-tmp" / "torch.whl").write_bytes(b"junk")
    (src / "model.safetensors").write_bytes(b"weights")
    dest = tmp_path / "snap-v1"
    manifest = ops.snapshot(src, dest, "v1")
    assert ops.verify(dest) == []
    copied = {e["path"] for e in manifest["files"]}
    assert copied == {"app/main.py", ".env.example", "requirements.txt"}
    assert ".env" in manifest["excluded"]
    assert not (dest / ".env").exists()
    assert "do-not-copy" not in (dest / ops.MANIFEST).read_text()


def test_snapshot_refusals(tmp_path):
    src = make_tree(tmp_path / "src")
    with pytest.raises(ops.Refusal):  # dest inside source
        ops.snapshot(src, src / "snap", "v1")
    with pytest.raises(ops.Refusal):  # bad label
        ops.snapshot(src, tmp_path / "s", "../evil")
    ops.snapshot(src, tmp_path / "s", "v1")
    with pytest.raises(ops.Refusal):  # never overwrite
        ops.snapshot(src, tmp_path / "s", "v1")


def test_snapshot_refuses_symlink(tmp_path):
    src = make_tree(tmp_path / "src")
    (src / "link.py").symlink_to(src / "app" / "main.py")
    with pytest.raises(ops.Refusal):
        ops.snapshot(src, tmp_path / "s", "v1")
    assert not (tmp_path / "s").exists()  # no half snapshot left


def test_verify_catches_tamper_missing_and_extra(tmp_path):
    src = make_tree(tmp_path / "src")
    dest = tmp_path / "s"
    ops.snapshot(src, dest, "v1")
    (dest / "app" / "main.py").write_text("# tampered\n")
    (dest / "requirements.txt").unlink()
    (dest / "planted.py").write_text("x\n")
    problems = ops.verify(dest)
    assert any(p.startswith("changed: app/main.py") for p in problems)
    assert any(p.startswith("missing: requirements.txt") for p in problems)
    assert any(p.startswith("unlisted extra") for p in problems)


def test_verify_rejects_traversal_in_manifest(tmp_path):
    dest = tmp_path / "s"
    dest.mkdir()
    (dest / ops.MANIFEST).write_text(json.dumps({
        "manifest_version": 1, "label": "x",
        "files": [{"path": "../outside.txt", "sha256": "0", "size": 1}],
    }))
    with pytest.raises(ops.Refusal):
        ops.verify(dest)


def test_restore_dry_run_then_rollback_keeps_previous(tmp_path):
    src = make_tree(tmp_path / "src", "v1")
    snap = tmp_path / "snap-v1"
    ops.snapshot(src, snap, "v1")
    live = make_tree(tmp_path / "live", "v2-broken")
    plan = ops.restore(snap, live, apply=False)
    assert plan["applied"] is False
    assert (live / "app" / "main.py").read_text() == "# v2-broken\n"
    plan = ops.restore(snap, live, apply=True)
    assert plan["applied"] is True and plan["label"] == "v1"
    assert (live / "app" / "main.py").read_text() == "# v1\n"
    assert not (live / ops.MANIFEST).exists()  # manifest stays in snap
    previous = Path(plan["previous_kept_at"])
    assert (previous / "app" / "main.py").read_text() == "# v2-broken\n"


def test_restore_refuses_tampered_snapshot_and_dangerous_target(tmp_path):
    src = make_tree(tmp_path / "src")
    snap = tmp_path / "s"
    ops.snapshot(src, snap, "v1")
    (snap / "app" / "main.py").write_text("# tampered\n")
    with pytest.raises(ops.Refusal):
        ops.restore(snap, tmp_path / "live", apply=True)
    assert not (tmp_path / "live").exists()
    with pytest.raises(ops.Refusal):
        ops.restore(snap, Path("/"), apply=True)


def test_prune_keeps_newest_and_never_last(tmp_path):
    src = make_tree(tmp_path / "src")
    root = tmp_path / "snaps"
    for i in range(3):
        dest = root / f"s{i}"
        ops.snapshot(src, dest, f"v{i}")
        os.utime(dest, (1000 + i, 1000 + i))
    (root / "not-a-snapshot").mkdir()
    plan = ops.prune(root, keep=2, apply=False)
    assert plan["pruned"] == ["s0"] and (root / "s0").exists()
    ops.prune(root, keep=2, apply=True)
    assert not (root / "s0").exists()
    assert (root / "s2").exists() and (root / "not-a-snapshot").exists()
    with pytest.raises(ops.Refusal):
        ops.prune(root, keep=0, apply=True)


def health_payload(**over):
    base = {"status": "ok", "version": "0.1.0", "store_ok": True,
            "shared_token_enabled": False, "device_auth_enabled": True,
            "is_fake_model": False, "queue_depth": 0, "running_jobs": 0}
    return {**base, **over}


def ready_payload(**over):
    base = {"status": "ready", "version": "0.1.0", "model_ready": True,
            "warmup_state": "ready"}
    return {**base, **over}


def test_health_gate_production_green_and_failures():
    assert ops.evaluate_health(health_payload(), 200, ready_payload(),
                               expect_fake=False) == []
    cases = [
        (health_payload(is_fake_model=True), 200, ready_payload()),
        (health_payload(store_ok=False), 200, ready_payload()),
        (health_payload(shared_token_enabled=True), 200, ready_payload()),
        (health_payload(device_auth_enabled=False), 200, ready_payload()),
        (health_payload(queue_depth=None), 200, ready_payload()),
        (health_payload(), 503, ready_payload(status="not_ready")),
        # warmup disabled proves nothing about production weights
        (health_payload(), 200, ready_payload(warmup_state="disabled")),
        (health_payload(), 200, ready_payload(version="9.9.9")),
        ("garbage", 200, ready_payload()),
    ]
    for health, status, ready in cases:
        assert ops.evaluate_health(health, status, ready,
                                   expect_fake=False), (health, ready)


def test_health_gate_local_fake_dev():
    assert ops.evaluate_health(
        health_payload(is_fake_model=True), 200,
        ready_payload(warmup_state="disabled"), expect_fake=True) == []


def test_health_url_rules():
    assert ops._validate_base_url("http://127.0.0.1:8000/",
                                  allow_remote=False)
    with pytest.raises(ops.Refusal):
        ops._validate_base_url("http://example.org", allow_remote=True)
    with pytest.raises(ops.Refusal):
        ops._validate_base_url("https://example.org", allow_remote=False)
    with pytest.raises(ops.Refusal):
        ops._validate_base_url("https://user:pw@example.org",
                               allow_remote=True)


def test_check_health_against_loopback_stub():
    payloads = {"/health": (200, health_payload(is_fake_model=True)),
                "/ready": (200, ready_payload())}

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            status, body = payloads[self.path]
            raw = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def log_message(self, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        url = f"http://127.0.0.1:{server.server_port}"
        code, _ = ops.check_health(url, expect_fake=True,
                                   allow_remote=False)
        assert code == 0
        code, lines = ops.check_health(url, expect_fake=False,
                                       allow_remote=False)
        assert code == 1 and any("is_fake_model" in x for x in lines)
    finally:
        server.shutdown()
    code, lines = ops.check_health("http://127.0.0.1:1",
                                   expect_fake=False, allow_remote=False,
                                   timeout=1.0)
    assert code == 3 and lines[0].startswith("UNKNOWN")


def test_cli_exit_codes(tmp_path, capsys):
    src = make_tree(tmp_path / "src")
    snap = tmp_path / "s"
    assert ops.main(["snapshot", "--source", str(src),
                     "--dest", str(snap), "--label", "v1"]) == 0
    assert ops.main(["verify", "--snapshot", str(snap)]) == 0
    (snap / "app" / "main.py").write_text("# tampered\n")
    assert ops.main(["verify", "--snapshot", str(snap)]) == 1
    assert ops.main(["restore", "--snapshot", str(snap),
                     "--target", str(tmp_path / "live")]) == 2
    capsys.readouterr()
