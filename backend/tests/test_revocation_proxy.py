# SPDX-License-Identifier: AGPL-3.0-or-later
"""Per-device revocation + trusted-proxy client-IP tests.

Revocation: one device cut off (analyze + job read), every other
device untouched, forged tokens learn nothing, file/CLI admin path
applies without restart. Proxy: X-Forwarded-For is honoured only
from an explicitly trusted peer, client-prepended spoof entries are
never reached, malformed chains fall back to the peer.
"""
import os
import stat
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.client_ip import parse_trusted_proxies, resolve_client_ip
from app.config import Settings
from app.device_revocation import (
    DeviceRevocationRegistry,
    extract_device_id,
    hash_device_id,
)
from app.main import create_app
from tests.conftest import make_wav_bytes

SECRET = "test-device-secret-" + "x" * 32
BACKEND = Path(__file__).resolve().parent.parent


@contextmanager
def device_client(tmp_audio_dir, client_host="testclient", **kw):
    kw.setdefault("device_token_secret", SECRET)
    app = create_app(Settings(tmp_dir=tmp_audio_dir, **kw))
    with TestClient(app, client=(client_host, 12345)) as c:
        yield c


def register(client, **kwargs):
    response = client.post("/v1/devices/register", **kwargs)
    assert response.status_code == 201, response.text
    return response.json()


def analyze(client, token):
    return client.post(
        "/v1/analyze",
        files={"file": ("r.wav", make_wav_bytes(2.0), "audio/wav")},
        data={"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"},
        headers={"Authorization": f"Bearer {token}"},
    )


def get_job(client, job_id, token):
    return client.get(
        f"/v1/jobs/{job_id}", headers={"Authorization": f"Bearer {token}"}
    )


def wait_done(client, job_id, token):
    deadline = time.time() + 5
    while time.time() < deadline:
        body = get_job(client, job_id, token).json()
        if body["status"] in ("succeeded", "failed"):
            return body
        time.sleep(0.02)
    raise AssertionError(body)


# -- revocation: API behaviour -------------------------------------------

def test_revoke_one_device_others_untouched(tmp_audio_dir):
    registry = DeviceRevocationRegistry()
    settings = Settings(tmp_dir=tmp_audio_dir, device_token_secret=SECRET)
    app = create_app(settings, device_revocation=registry)
    with TestClient(app) as c:
        alice, bob = register(c), register(c)
        alice_job = analyze(c, alice["device_token"]).json()["job_id"]
        wait_done(c, alice_job, alice["device_token"])

        assert registry.revoke(alice["device_id"]) is True
        assert registry.revoke(alice["device_id"]) is False  # idempotent

        # Alice: new submissions AND reading her old job are cut off.
        r = analyze(c, alice["device_token"])
        assert r.status_code == 401
        assert r.json()["detail"]["code"] == "DEVICE_TOKEN_REVOKED"
        r = get_job(c, alice_job, alice["device_token"])
        assert r.status_code == 401
        assert r.json()["detail"]["code"] == "DEVICE_TOKEN_REVOKED"

        # Bob: completely unaffected.
        bob_job = analyze(c, bob["device_token"])
        assert bob_job.status_code == 202
        assert wait_done(c, bob_job.json()["job_id"],
                         bob["device_token"])["status"] == "succeeded"

        # A fresh registration (new identity) still works: revocation
        # cuts off one identity, it is not a person/IP ban.
        carol = register(c)
        assert carol["device_id"] != alice["device_id"]
        assert analyze(c, carol["device_token"]).status_code == 202

        # Unrevoke restores the same token (false-positive undo).
        assert registry.unrevoke(alice["device_id"]) is True
        assert get_job(c, alice_job, alice["device_token"]).status_code == 200


def test_forged_token_for_revoked_id_is_invalid_not_revoked(tmp_audio_dir):
    registry = DeviceRevocationRegistry()
    settings = Settings(tmp_dir=tmp_audio_dir, device_token_secret=SECRET)
    with TestClient(create_app(settings, device_revocation=registry)) as c:
        alice = register(c)
        registry.revoke(alice["device_id"])
        parts = alice["device_token"].split(".")
        forged = ".".join(parts[:-1] + ["A" * 43])
        r = analyze(c, forged)
        assert r.status_code == 401
        # No oracle: revocation state is revealed only to a valid token.
        assert r.json()["detail"]["code"] == "DEVICE_TOKEN_INVALID"


def test_revocation_file_applies_without_restart(tmp_audio_dir, tmp_path):
    revoked_file = tmp_path / "revoked.txt"
    revoked_file.write_text("", encoding="ascii")
    with device_client(
        tmp_audio_dir, revoked_devices_file=revoked_file
    ) as c:
        alice, bob = register(c), register(c)
        assert analyze(c, alice["device_token"]).status_code == 202
        # Admin edits the file out-of-band (as the CLI does); the very
        # next request sees it, Bob does not.
        DeviceRevocationRegistry(path=revoked_file).revoke(alice["device_id"])
        r = analyze(c, alice["device_token"])
        assert r.status_code == 401
        assert r.json()["detail"]["code"] == "DEVICE_TOKEN_REVOKED"
        assert analyze(c, bob["device_token"]).status_code == 202


def test_revocation_file_missing_or_corrupt_fails_startup(
    tmp_audio_dir, tmp_path
):
    with pytest.raises(OSError):
        create_app(Settings(
            tmp_dir=tmp_audio_dir, device_token_secret=SECRET,
            revoked_devices_file=tmp_path / "does-not-exist.txt",
        ))
    corrupt = tmp_path / "corrupt.txt"
    corrupt.write_text("not-a-hash\n", encoding="ascii")
    with pytest.raises(ValueError, match="line 1"):
        create_app(Settings(
            tmp_dir=tmp_audio_dir, device_token_secret=SECRET,
            revoked_devices_file=corrupt,
        ))


def test_runtime_corruption_keeps_last_good_set(tmp_path):
    path = tmp_path / "revoked.txt"
    path.write_text("", encoding="ascii")
    registry = DeviceRevocationRegistry(path=path)
    victim = "a" * 32
    registry.revoke(victim)
    assert registry.is_revoked(victim)
    path.write_text("garbage\n", encoding="ascii")
    # Last good set stays in force; no exception leaks into requests.
    assert registry.is_revoked(victim)
    assert not registry.is_revoked("b" * 32)


def test_revocation_file_deletion_keeps_last_good_and_logs_once(
    tmp_path, caplog
):
    import logging

    path = tmp_path / "revoked.txt"
    path.write_text("", encoding="ascii")
    registry = DeviceRevocationRegistry(path=path)
    victim = "a" * 32
    registry.revoke(victim)
    path.unlink()
    with caplog.at_level(logging.ERROR, logger="isghaa.device_revocation"):
        # Last good set stays in force, and the disappearance is
        # logged exactly once — not silently, not per request.
        assert registry.is_revoked(victim)
        assert registry.is_revoked(victim)
        assert not registry.is_revoked("b" * 32)
    assert caplog.text.count("NOT applying") == 1
    # Recreating the file (CLI first-use path) applies again.
    path.write_text("", encoding="ascii")
    assert not registry.is_revoked(victim)
    # Ambiguous construction is refused, never silently dropped.
    with pytest.raises(ValueError, match="authoritative"):
        DeviceRevocationRegistry(path=path, initial_device_ids=(victim,))


def test_extract_device_id_forms():
    device_id = "0123456789abcdef" * 2
    assert extract_device_id(device_id) == device_id
    assert extract_device_id(f"device:{device_id}") == device_id
    assert extract_device_id(f"v1.{device_id}.1.2." + "A" * 43) == device_id
    for bad in ("", "xyz", "device:xyz", "v1.short.1.2.sig", "A" * 32):
        with pytest.raises(ValueError):
            extract_device_id(bad)


def test_admin_cli_revoke_check_unrevoke(tmp_path):
    path = tmp_path / "state" / "revoked.txt"
    device_id = "c" * 32
    token = f"v1.{device_id}.1.9999999999." + "A" * 43
    env = {**os.environ, "ISGHAA_REVOKED_DEVICES_FILE": str(path)}

    def cli(*args):
        return subprocess.run(
            [sys.executable, "scripts/revoke_device.py", *args],
            cwd=BACKEND, env=env, capture_output=True, text=True,
        )

    # Revoke by pasting the (leaked) token; it is never echoed/stored.
    r = cli("revoke", token)
    assert r.returncode == 0, r.stderr
    assert token not in r.stdout and device_id not in r.stdout
    stored = path.read_text(encoding="ascii")
    assert stored.strip() == hash_device_id(device_id)
    assert device_id not in stored
    assert stat.S_IMODE(path.stat().st_mode) == 0o600

    assert cli("check", device_id).returncode == 0
    assert cli("check", "d" * 32).returncode == 1
    listed = cli("list")
    assert hash_device_id(device_id) in listed.stdout
    assert cli("revoke", device_id).stdout.strip() == "already revoked"
    assert cli("unrevoke", f"device:{device_id}").returncode == 0
    assert cli("check", device_id).returncode == 1
    assert cli("revoke", "not-an-id").returncode != 0


# -- trusted proxy: unit ---------------------------------------------------

def resolve(peer, xff, trusted=()):
    return resolve_client_ip(peer, xff, parse_trusted_proxies(trusted))


def test_xff_ignored_from_untrusted_peer():
    # Default (trust nobody) and explicit list not containing the peer:
    # rotating spoofed headers cannot change the limit key.
    assert resolve("203.0.113.9", "1.1.1.1") == "203.0.113.9"
    assert resolve("203.0.113.9", "2.2.2.2", ("127.0.0.1",)) == "203.0.113.9"
    assert resolve("testclient", "1.1.1.1", ("127.0.0.1",)) == "testclient"
    assert resolve(None, "1.1.1.1", ("127.0.0.1",)) == "unknown"


def test_xff_from_trusted_proxy_rightmost_untrusted():
    trusted = ("127.0.0.1",)
    assert resolve("127.0.0.1", "198.51.100.7", trusted) == "198.51.100.7"
    # Client prepended a spoof; the appending proxy added the real
    # client to its right — the spoof is never reached.
    assert resolve(
        "127.0.0.1", "1.1.1.1, 198.51.100.7", trusted
    ) == "198.51.100.7"
    # Two trusted hops: walk past both.
    trusted2 = ("127.0.0.1", "10.0.0.0/8")
    assert resolve(
        "127.0.0.1", "198.51.100.7, 10.0.0.5", trusted2
    ) == "198.51.100.7"
    # Every hop trusted: no untrusted boundary proves the
    # leftmost entry was not prepended by a client inside the
    # trusted range, so resolution falls to the rightmost entry
    # (the one the direct peer appended) — tighter bucketing,
    # never a spoofed origin. See
    # test_client_ip_all_trusted_review_ah.py.
    assert resolve(
        "127.0.0.1", "10.0.0.9, 10.0.0.5", trusted2
    ) == "10.0.0.5"
    # No header from a trusted proxy: bucket by the proxy itself.
    assert resolve("127.0.0.1", None, trusted) == "127.0.0.1"
    assert resolve("127.0.0.1", "", trusted) == "127.0.0.1"


def test_xff_malformed_chain_falls_back_to_peer():
    trusted = ("127.0.0.1",)
    for xff in (
        "not-an-ip",
        "198.51.100.7, garbage",      # one bad entry poisons the chain
        "198.51.100.7,,10.0.0.1",     # empty entry
        "198.51.100.7:1234",          # ports are not XFF
        "[2001:db8::1]",              # brackets are not XFF
        "fe80::1%eth0",               # zone id
        ", ".join(["198.51.100.7"] * 17),  # oversized chain
        "1" * 2000,                   # oversized header
    ):
        assert resolve("127.0.0.1", xff, trusted) == "127.0.0.1", xff


def test_xff_ipv6_and_mapped_ipv4_normalized():
    trusted = ("::1", "127.0.0.1")
    assert resolve("::1", "2001:0db8:0000::0001", trusted) == "2001:db8::1"
    # IPv4-mapped peer matches the IPv4 trust entry and bucket.
    assert resolve(
        "::ffff:127.0.0.1", "198.51.100.7", trusted
    ) == "198.51.100.7"
    assert resolve("127.0.0.1", "::ffff:198.51.100.7", trusted) == "198.51.100.7"


def test_trusted_proxy_config_rejects_wildcards_and_garbage(tmp_audio_dir):
    for bad in (("0.0.0.0/0",), ("::/0",), ("not-an-ip",), ("10.0.0.0/33",)):
        with pytest.raises(ValueError):
            Settings(tmp_dir=tmp_audio_dir, trusted_proxy_ips=bad)
    # A CIDR with host bits set is refused, not silently widened
    # from one proxy address to trusting its whole network.
    with pytest.raises(ValueError):
        Settings(tmp_dir=tmp_audio_dir, trusted_proxy_ips=("10.0.0.5/8",))
    # Narrow entries are fine, including CIDRs.
    Settings(tmp_dir=tmp_audio_dir,
             trusted_proxy_ips=("127.0.0.1", "10.0.0.0/8", "::1"))
    # IPv4-mapped trust entries match the normalised IPv4 peer.
    assert resolve(
        "127.0.0.1", "198.51.100.7", ("::ffff:127.0.0.1",)
    ) == "198.51.100.7"
    assert resolve(
        "::ffff:10.0.0.5", "198.51.100.7", ("::ffff:10.0.0.0/104",)
    ) == "198.51.100.7"


def test_env_parsing_for_both_settings(monkeypatch, tmp_path):
    monkeypatch.setenv("ISGHAA_TRUSTED_PROXY_IPS", "127.0.0.1, 10.0.0.0/8")
    monkeypatch.setenv(
        "ISGHAA_REVOKED_DEVICES_FILE", str(tmp_path / "revoked.txt")
    )
    settings = Settings.from_env()
    assert settings.trusted_proxy_ips == ("127.0.0.1", "10.0.0.0/8")
    assert settings.revoked_devices_file == tmp_path / "revoked.txt"


# -- trusted proxy: rate-limit integration ---------------------------------

def test_register_limit_per_real_ip_behind_trusted_proxy(tmp_audio_dir):
    with device_client(
        tmp_audio_dir, client_host="127.0.0.1",
        trusted_proxy_ips=("127.0.0.1",),
        device_register_rate_limit_per_minute=2,
    ) as c:
        one = {"X-Forwarded-For": "198.51.100.7"}
        assert register(c, headers=one) and register(c, headers=one)
        # Same real client, spoofed prepend: still the same bucket.
        spoof = {"X-Forwarded-For": "1.1.1.1, 198.51.100.7"}
        assert c.post("/v1/devices/register", headers=spoof).status_code == 429
        # A different real client behind the same proxy is not blocked
        # by the first client's limit (the original proxy collapse).
        other = {"X-Forwarded-For": "198.51.100.8"}
        assert register(c, headers=other)


def test_rate_limiter_cleanup_scan_is_throttled():
    import time
    from collections import deque

    from app.main import _RateLimiter

    limiter = _RateLimiter(20)
    now = time.monotonic()
    # 10k+ buckets idle for a full window (rotated keys).
    for i in range(10001):
        limiter._hits[(f"192.0.2.{i % 256}", f"id-{i}")] = deque([now - 120])
    # A cleanup just ran: this request must not rescan everything.
    limiter._last_cleanup = now
    assert limiter.allow(("198.51.100.7", "new")) is None
    assert len(limiter._hits) > 10000
    # Once the throttle interval passes, idle buckets are dropped.
    limiter._last_cleanup = now - 11
    assert limiter.allow(("198.51.100.7", "new")) is None
    assert len(limiter._hits) == 1


def test_register_limit_spoofed_xff_from_direct_client(tmp_audio_dir):
    # No trusted proxies configured: direct client rotating
    # X-Forwarded-For stays in its own peer bucket.
    with device_client(
        tmp_audio_dir, client_host="203.0.113.9",
        device_register_rate_limit_per_minute=2,
    ) as c:
        assert register(c, headers={"X-Forwarded-For": "1.1.1.1"})
        assert register(c, headers={"X-Forwarded-For": "2.2.2.2"})
        r = c.post(
            "/v1/devices/register", headers={"X-Forwarded-For": "3.3.3.3"}
        )
        assert r.status_code == 429
