# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local release snapshot / rollback / health tool. Deploys nothing.

This is the testable half of docs/release-rollback.md: it snapshots a
release tree (code + config *templates*) with a SHA-256 manifest,
verifies a snapshot, restores one into a local directory (the rollback
step, dry-run by default), prunes old snapshots, and checks a running
backend's /health + /ready. It never starts/stops a service, never
touches a remote host, and never copies secrets: ``.env`` (anything but
``.env.example``), key/credential files, ``.venv``, caches and temp
audio are excluded and named in the manifest's ``excluded`` list.
Real env files / DB dumps stay the operator's encrypted-backup job
(runbook section 9) — a snapshot here is code, not a secret backup.

Exit codes: 0 ok, 1 check failed (verify/health), 2 usage/safety
refusal, 3 unreachable/malformed health payload (never silently ok).
"""
from __future__ import annotations

import argparse
import hashlib
import ipaddress
import json
import os
import re
import shutil
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

MANIFEST = "release-manifest.json"
MANIFEST_VERSION = 1
EXCLUDE_DIRS = {".venv", "__pycache__", ".pytest_cache", ".git",
                "tmp-audio", "node_modules", ".pip-tmp", "build-tmp",
                ".cache", "dist", "build"}
# Binaries/weights/archives never belong in a code snapshot: model
# weights are re-downloaded + SHA-checked (runbook 3.3), wheels and
# build junk only blow the backup up (a 223MB torch wheel in
# .pip-tmp filled /tmp on the first real drill).
EXCLUDE_SUFFIXES = (".pyc", ".wav", ".mp3", ".m4a", ".whl",
                    ".safetensors", ".bin", ".pt", ".pth", ".onnx",
                    ".gguf", ".zip", ".tar", ".gz", ".tgz")
MAX_FILE_BYTES = 64 << 20  # a bigger file is not release source
_SECRET_NAME = re.compile(
    r"(^\.env($|\.)(?!example$)|.*\.(pem|key|p12|pfx|keystore|jks)$|"
    r"^id_(rsa|ed25519|ecdsa)($|\.)|credential|secret)",
    re.IGNORECASE)
_LABEL = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")


class Refusal(Exception):
    """Safety refusal: nothing was changed."""


def _is_secret_name(name: str) -> bool:
    return bool(_SECRET_NAME.search(name)) and name != ".env.example"


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _walk(source: Path) -> tuple[list[Path], list[str]]:
    """(files to copy, excluded relative names). Refuses symlinks."""
    files, excluded = [], []
    for root, dirs, names in os.walk(source):
        root_p = Path(root)
        keep = []
        for d in sorted(dirs):
            rel = (root_p / d).relative_to(source).as_posix()
            if (root_p / d).is_symlink():
                raise Refusal(f"symlink in source tree: {rel}")
            if d in EXCLUDE_DIRS or d.endswith(("-tmp", ".egg-info")):
                excluded.append(rel + "/")
            else:
                keep.append(d)
        dirs[:] = keep
        for name in sorted(names):
            rel = (root_p / name).relative_to(source).as_posix()
            if (root_p / name).is_symlink():
                raise Refusal(f"symlink in source tree: {rel}")
            if name == MANIFEST or _is_secret_name(name) \
                    or name.lower().endswith(EXCLUDE_SUFFIXES) \
                    or (root_p / name).stat().st_size > MAX_FILE_BYTES:
                excluded.append(rel)
            else:
                files.append(root_p / name)
    return files, excluded


def snapshot(source: Path, dest: Path, label: str) -> dict:
    if not _LABEL.match(label):
        raise Refusal(f"invalid label: {label!r}")
    source, dest = source.resolve(), dest.resolve()
    if not source.is_dir():
        raise Refusal(f"source is not a directory: {source}")
    if dest == source or source in dest.parents or dest in source.parents:
        raise Refusal("snapshot dest must be outside the source tree")
    if dest.exists():
        raise Refusal(f"dest already exists (never overwrite): {dest}")
    files, excluded = _walk(source)
    if not files:
        raise Refusal("source tree has no files to snapshot")
    entries = []
    try:
        for src in files:
            rel = src.relative_to(source)
            target = dest / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, target)
            entries.append({"path": rel.as_posix(),
                            "sha256": _sha256(target),
                            "size": target.stat().st_size})
        manifest = {
            "manifest_version": MANIFEST_VERSION,
            "label": label,
            "created_at": datetime.now(timezone.utc).isoformat(),
            "files": entries,
            "excluded": excluded,
            "note": "code/config templates only; no secrets, no env, "
                    "no model weights, no audio",
        }
        (dest / MANIFEST).write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8")
    except BaseException:
        shutil.rmtree(dest, ignore_errors=True)  # no half snapshots
        raise
    return manifest


def _load_manifest(snap: Path) -> dict:
    path = snap / MANIFEST
    if not path.is_file():
        raise Refusal(f"no {MANIFEST} in {snap}")
    try:
        manifest = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise Refusal(f"unreadable manifest: {exc}") from exc
    if not isinstance(manifest, dict) \
            or manifest.get("manifest_version") != MANIFEST_VERSION \
            or not isinstance(manifest.get("files"), list):
        raise Refusal("manifest shape/version not recognised")
    for entry in manifest["files"]:
        rel = entry.get("path") if isinstance(entry, dict) else None
        if not isinstance(rel, str) or not rel \
                or Path(rel).is_absolute() or ".." in Path(rel).parts \
                or _is_secret_name(Path(rel).name):
            raise Refusal(f"unsafe path in manifest: {rel!r}")
    return manifest


def verify(snap: Path) -> list[str]:
    """Problem lines; empty = snapshot intact (the backup check)."""
    snap = snap.resolve()
    manifest = _load_manifest(snap)
    problems, listed = [], set()
    for entry in manifest["files"]:
        rel, listed = entry["path"], listed | {entry["path"]}
        target = snap / rel
        if target.is_symlink() or not target.is_file():
            problems.append(f"missing: {rel}")
        elif target.stat().st_size != entry.get("size") \
                or _sha256(target) != entry.get("sha256"):
            problems.append(f"changed: {rel}")
    for root, _dirs, names in os.walk(snap):
        for name in names:
            rel = (Path(root) / name).relative_to(snap).as_posix()
            if rel != MANIFEST and rel not in listed:
                problems.append(f"unlisted extra file: {rel}")
    return problems


def restore(snap: Path, target: Path, *, apply: bool) -> dict:
    """Rollback: put a verified snapshot at target, keeping the old tree.

    Dry-run unless apply. On apply the current target (if any) is
    renamed to a sibling ``<name>.pre-rollback-<UTC>`` — never deleted —
    and the snapshot is staged beside the target then renamed into
    place; a failure mid-swap renames the old tree back.
    """
    snap, target = snap.resolve(), target.resolve()
    if target == Path(target.anchor) or target == Path.home().resolve():
        raise Refusal(f"refusing to restore over {target}")
    if snap == target or snap in target.parents or target in snap.parents:
        raise Refusal("snapshot and target must be separate trees")
    problems = verify(snap)
    if problems:
        raise Refusal("snapshot failed verification: "
                      + "; ".join(problems[:5]))
    manifest = _load_manifest(snap)
    plan = {"label": manifest.get("label"),
            "files": len(manifest["files"]),
            "target": str(target), "applied": False,
            "previous_kept_at": None}
    if not apply:
        return plan
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    staging = target.with_name(f".{target.name}.staging-{os.getpid()}")
    previous = target.with_name(f"{target.name}.pre-rollback-{stamp}")
    if staging.exists() or previous.exists():
        raise Refusal("staging/previous path already exists; retry later")
    target.parent.mkdir(parents=True, exist_ok=True)
    try:
        shutil.copytree(snap, staging,
                        ignore=shutil.ignore_patterns(MANIFEST))
        if target.exists():
            target.rename(previous)
            plan["previous_kept_at"] = str(previous)
        try:
            staging.rename(target)
        except BaseException:
            if plan["previous_kept_at"] and not target.exists():
                previous.rename(target)  # put the old tree back
                plan["previous_kept_at"] = None
            raise
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    plan["applied"] = True
    return plan


def prune(root: Path, keep: int, *, apply: bool) -> dict:
    """Drop oldest snapshots under root beyond keep (dry-run default).

    Only directories holding a valid manifest count as snapshots;
    anything else under root is left untouched.
    """
    if keep < 1:
        raise Refusal("keep must be >= 1 (never prune the last snapshot)")
    root = root.resolve()
    if not root.is_dir():
        raise Refusal(f"not a directory: {root}")
    snaps = []
    for child in root.iterdir():
        if child.is_dir() and not child.is_symlink() \
                and (child / MANIFEST).is_file():
            try:
                _load_manifest(child)
            except Refusal:
                continue
            snaps.append(child)
    snaps.sort(key=lambda p: p.stat().st_mtime)
    doomed = snaps[:-keep] if len(snaps) > keep else []
    if apply:
        for path in doomed:
            shutil.rmtree(path)
    return {"kept": [p.name for p in snaps if p not in doomed],
            "pruned": [p.name for p in doomed], "applied": apply}


# --- health / readiness gate -------------------------------------------

def evaluate_health(health: object, ready_status: int, ready: object,
                    *, expect_fake: bool) -> list[str]:
    """Problem lines for /health + /ready payloads; empty = green.

    Production gate by default (expect_fake=False): a fake model, a
    shared token, disabled device auth, a down store or a non-ready
    model all fail. Local dev passes expect_fake=True explicitly.
    """
    if not isinstance(health, dict) or not isinstance(ready, dict):
        return ["malformed: health/ready payload is not a JSON object"]
    problems = []
    if health.get("status") != "ok":
        problems.append(f"health status={health.get('status')!r}")
    if health.get("store_ok") is not True:
        problems.append("store_ok is not true")
    if health.get("shared_token_enabled") is not False:
        problems.append("shared_token_enabled is not false")
    if health.get("device_auth_enabled") is not True:
        problems.append("device_auth_enabled is not true")
    if health.get("is_fake_model") is not expect_fake:
        problems.append(
            f"is_fake_model={health.get('is_fake_model')!r}, "
            f"expected {expect_fake}")
    if any(not isinstance(health.get(k), int)
           or isinstance(health.get(k), bool)
           for k in ("queue_depth", "running_jobs")):
        problems.append("queue_depth/running_jobs not integers")
    if ready_status != 200 or ready.get("status") != "ready":
        problems.append(f"ready: HTTP {ready_status} "
                        f"status={ready.get('status')!r}")
    if ready.get("model_ready") is not True:
        problems.append("model_ready is not true")
    # Production requires a real warmup; "disabled" proves nothing
    # about the weights and is only tolerated for local fake dev.
    if ready.get("warmup_state") not in (
            ("ready", "disabled") if expect_fake else ("ready",)):
        problems.append(f"warmup_state={ready.get('warmup_state')!r}")
    if ready.get("version") != health.get("version"):
        problems.append("health/ready version mismatch")
    return problems


def _validate_base_url(url: str, *, allow_remote: bool) -> str:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise Refusal(f"invalid URL: {url!r}")
    if parsed.username or parsed.password:
        raise Refusal("URL must not embed credentials")
    host = parsed.hostname
    loopback = host == "localhost"
    if not loopback:
        try:
            loopback = ipaddress.ip_address(host).is_loopback
        except ValueError:
            loopback = False
    if not loopback and not allow_remote:
        raise Refusal("non-loopback URL requires --allow-remote")
    if not loopback and parsed.scheme != "https":
        raise Refusal("remote URL must be https")
    return url.rstrip("/")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):  # noqa: D102
        return None


def _get_json(url: str, timeout: float) -> tuple[int, object]:
    opener = urllib.request.build_opener(_NoRedirect)
    try:
        with opener.open(url, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read(1 << 20))
    except urllib.error.HTTPError as exc:  # /ready 503 still has a body
        try:
            return exc.code, json.loads(exc.read(1 << 20))
        except ValueError:
            return exc.code, None


def check_health(base_url: str, *, expect_fake: bool, allow_remote: bool,
                 timeout: float = 5.0) -> tuple[int, list[str]]:
    base = _validate_base_url(base_url, allow_remote=allow_remote)
    try:
        h_status, health = _get_json(f"{base}/health", timeout)
        r_status, ready = _get_json(f"{base}/ready", timeout)
    except (OSError, ValueError) as exc:
        return 3, [f"UNKNOWN: unreachable/malformed: {exc}"]
    if h_status != 200:
        return 3, [f"UNKNOWN: /health HTTP {h_status}"]
    problems = evaluate_health(health, r_status, ready,
                               expect_fake=expect_fake)
    return (1, problems) if problems else (0, ["health+ready green"])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("snapshot", help="snapshot a release tree")
    p.add_argument("--source", required=True)
    p.add_argument("--dest", required=True)
    p.add_argument("--label", required=True)
    p = sub.add_parser("verify", help="verify a snapshot (backup check)")
    p.add_argument("--snapshot", required=True)
    p = sub.add_parser("restore", help="rollback: restore a snapshot")
    p.add_argument("--snapshot", required=True)
    p.add_argument("--target", required=True)
    p.add_argument("--apply", action="store_true",
                   help="actually swap trees (default: dry-run)")
    p = sub.add_parser("prune", help="prune old snapshots under a root")
    p.add_argument("--root", required=True)
    p.add_argument("--keep", type=int, required=True)
    p.add_argument("--apply", action="store_true")
    p = sub.add_parser("health", help="gate on /health + /ready")
    p.add_argument("--base-url", default="http://127.0.0.1:8000")
    p.add_argument("--expect-fake", action="store_true",
                   help="local dev only: expect the fake model")
    p.add_argument("--allow-remote", action="store_true")
    p.add_argument("--timeout", type=float, default=5.0)
    args = parser.parse_args(argv)
    try:
        if args.cmd == "snapshot":
            m = snapshot(Path(args.source), Path(args.dest), args.label)
            print(f"snapshot {m['label']}: {len(m['files'])} files, "
                  f"{len(m['excluded'])} excluded -> {args.dest}")
            return 0
        if args.cmd == "verify":
            problems = verify(Path(args.snapshot))
            print("\n".join(problems) if problems
                  else f"verify ok: {args.snapshot}")
            return 1 if problems else 0
        if args.cmd == "restore":
            plan = restore(Path(args.snapshot), Path(args.target),
                           apply=args.apply)
            print(json.dumps(plan, ensure_ascii=False))
            if not args.apply:
                print("dry-run: nothing changed; re-run with --apply")
            return 0
        if args.cmd == "prune":
            print(json.dumps(prune(Path(args.root), args.keep,
                                   apply=args.apply),
                             ensure_ascii=False))
            return 0
        code, lines = check_health(
            args.base_url, expect_fake=args.expect_fake,
            allow_remote=args.allow_remote, timeout=args.timeout)
        print("\n".join(lines))
        return code
    except Refusal as exc:
        print(f"refused: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
