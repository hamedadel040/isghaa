#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Admin CLI: revoke/unrevoke ONE anonymous device token.

Usage (from backend/, on the host that runs the API — there is
deliberately no HTTP admin endpoint or admin credential):

    ISGHAA_REVOKED_DEVICES_FILE=/var/lib/isghaa/revoked-devices.txt \
      .venv/bin/python scripts/revoke_device.py revoke <device_id|device:<id>|v1.…token>
    ... revoke_device.py unrevoke <device_id|...>
    ... revoke_device.py check <device_id|...>   # exit 0 revoked, 1 not
    ... revoke_device.py list                    # stored hashes only

``--file PATH`` overrides the environment variable. The running app
must have the same ISGHAA_REVOKED_DEVICES_FILE set; it re-reads the
file on change, so revocation applies to the next request with no
restart and no effect on any other device. The file stores only
SHA-256 hashes of device ids (mode 0600, atomic replace); a pasted
token is parsed for its id and never printed or stored.

Multi-host: run this against (or sync the file to) every instance —
the deny-list is host-local by design. See
docs/device-revocation-and-proxy.md.
"""
from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.device_revocation import (  # noqa: E402
    DeviceRevocationRegistry,
    extract_device_id,
    hash_device_id,
)

# Writer serialization (thread + flock) lives in
# DeviceRevocationRegistry._mutate itself, so CLI and programmatic
# writers share one lock; holding a second flock here on the same
# sidecar would deadlock against it (flock conflicts across separate
# opens even within one process).


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Revoke/unrevoke one Isghaa device token (deny-list file)."
    )
    parser.add_argument(
        "--file",
        default=os.getenv("ISGHAA_REVOKED_DEVICES_FILE"),
        help="revoked-devices file (default: $ISGHAA_REVOKED_DEVICES_FILE)",
    )
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("revoke", "unrevoke", "check"):
        sub.add_parser(name).add_argument(
            "device", help="device_id, device:<id>, or a full v1 device token"
        )
    sub.add_parser("list")
    args = parser.parse_args(argv)

    if not args.file:
        parser.error(
            "--file or ISGHAA_REVOKED_DEVICES_FILE is required "
            "(same path the API runs with)"
        )
    path = Path(args.file)

    try:
        device_id = (
            extract_device_id(args.device) if args.command != "list" else None
        )
    except ValueError as exc:
        parser.error(str(exc))

    try:
        # First use creates an empty deny-list; afterwards the
        # app's fail-fast startup check applies to this file too.
        # O_EXCL + FileExistsError keeps two first-use CLIs racing
        # here from failing each other; the mutation itself is
        # serialized inside the registry.
        path.parent.mkdir(parents=True, exist_ok=True)
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            os.close(fd)
        except FileExistsError:
            pass
        registry = DeviceRevocationRegistry(path=path)
        if args.command == "list":
            for hashed in sorted(registry.hashes()):
                print(hashed)
            print(f"# {len(registry)} revoked device(s)", file=sys.stderr)
            return 0
        assert device_id is not None
        if args.command == "check":
            revoked = registry.is_revoked(device_id)
            print("revoked" if revoked else "not revoked")
            return 0 if revoked else 1
        if args.command == "revoke":
            changed = registry.revoke(device_id)
            print(
                f"revoked {hash_device_id(device_id)[:12]}…"
                if changed else "already revoked"
            )
            return 0
        changed = registry.unrevoke(device_id)
        print(
            f"unrevoked {hash_device_id(device_id)[:12]}…"
            if changed else "was not revoked"
        )
        return 0
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
