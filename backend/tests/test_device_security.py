# SPDX-License-Identifier: AGPL-3.0-or-later
"""Anonymous device identity security tests.

Covers: signed-token issuance, forged/expired/tampered rejection,
job-read impersonation, quota isolation (including via a spoofed
X-Client-Id and via the legacy shared token), registration abuse
limits, and fail-closed configuration.
"""
import time
from contextlib import contextmanager

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.device_auth import (
    DeviceTokenError,
    issue_device_token,
    verify_device_token,
)
from app.main import create_app
from app.quota import DailyQuota
from tests.conftest import make_wav_bytes

SECRET = "test-device-secret-" + "x" * 32
OTHER_SECRET = "other-device-secret-" + "y" * 32


@contextmanager
def device_client(tmp_audio_dir, **kw):
    kw.setdefault("device_token_secret", SECRET)
    with TestClient(create_app(Settings(tmp_dir=tmp_audio_dir, **kw))) as c:
        yield c


def register(client, **kwargs):
    response = client.post("/v1/devices/register", **kwargs)
    assert response.status_code == 201, response.text
    return response.json()


def analyze(client, *, token=None, client_id=None, shared=None, seconds=2.0):
    headers = {}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    elif shared:
        headers["Authorization"] = f"Bearer {shared}"
    if client_id:
        headers["X-Client-Id"] = client_id
    return client.post(
        "/v1/analyze",
        files={"file": ("r.wav", make_wav_bytes(seconds), "audio/wav")},
        data={"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"},
        headers=headers,
    )


def get_job(client, job_id, *, token=None, client_id=None, shared=None):
    headers = {}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    elif shared:
        headers["Authorization"] = f"Bearer {shared}"
    if client_id:
        headers["X-Client-Id"] = client_id
    return client.get(f"/v1/jobs/{job_id}", headers=headers)


def wait_done(client, job_id, token):
    deadline = time.time() + 5
    while time.time() < deadline:
        body = get_job(client, job_id, token=token).json()
        if body["status"] in ("succeeded", "failed"):
            return body
        time.sleep(0.02)
    raise AssertionError(body)


# -- issuance -----------------------------------------------------------

def test_register_issues_signed_token_and_analyze_works(tmp_audio_dir):
    with device_client(tmp_audio_dir) as c:
        health = c.get("/health").json()
        assert health["device_auth_enabled"] is True
        assert health["shared_token_enabled"] is False
        body = register(c)
        assert body["token_type"] == "device"
        assert body["device_token"].startswith(f"v1.{body['device_id']}.")
        assert verify_device_token(SECRET, body["device_token"]) == body["device_id"]
        # No account/personal fields are issued or required.
        assert not ({"email", "name", "phone", "user_id"} & body.keys())
        response = analyze(c, token=body["device_token"])
        assert response.status_code == 202
        assert response.json()["quota"]["quota_day"]  # reservation day
        job = wait_done(c, response.json()["job_id"], body["device_token"])
        assert job["status"] == "succeeded"
        assert job["audio_deleted"] is True


def test_register_ignores_client_supplied_id(tmp_audio_dir):
    with device_client(tmp_audio_dir) as c:
        claimed = "a" * 32
        body = register(
            c, json={"device_id": claimed},
            headers={"X-Client-Id": claimed},
        )
        assert body["device_id"] != claimed
        assert register(c)["device_id"] != body["device_id"]


def test_registration_disabled_without_secret(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings)) as c:
        r = c.post("/v1/devices/register")
        assert r.status_code == 503
        assert r.json()["detail"]["code"] == "DEVICE_REGISTRATION_DISABLED"


def test_registration_rate_limited(tmp_audio_dir):
    with device_client(
        tmp_audio_dir, device_register_rate_limit_per_minute=2
    ) as c:
        assert register(c) and register(c)
        third = c.post("/v1/devices/register")
        assert third.status_code == 429
        assert int(third.headers["retry-after"]) >= 1
        assert third.headers["cache-control"] == "no-store"


def test_weak_secret_and_bad_ttl_rejected(tmp_audio_dir):
    with pytest.raises(ValueError, match="32"):
        Settings(tmp_dir=tmp_audio_dir, device_token_secret="short")
    with pytest.raises(ValueError):
        Settings(tmp_dir=tmp_audio_dir, device_token_secret=SECRET,
                 device_token_ttl_seconds=0)


# -- forged / expired ----------------------------------------------------

def test_forged_tampered_and_wrong_secret_rejected(tmp_audio_dir):
    with device_client(tmp_audio_dir) as c:
        victim = register(c)
        attacker = register(c)
        token = victim["device_token"]
        parts = token.split(".")
        flipped_sig = parts[-1][:-1] + ("A" if parts[-1][-1] != "A" else "B")
        forged_tokens = [
            ".".join(parts[:-1] + [flipped_sig]),                # bad sig
            token.replace(victim["device_id"], attacker["device_id"]),  # swapped id
            issue_device_token(OTHER_SECRET, 3600).token,        # wrong secret
            "v1.not-a-device.1.9999999999." + "A" * 43,         # malformed id
            "v1.garbage",
        ]
        for forged in forged_tokens:
            r = analyze(c, token=forged)
            assert r.status_code == 401, forged
            assert r.json()["detail"]["code"] == "DEVICE_TOKEN_INVALID"
            assert get_job(c, "whatever", token=forged).status_code == 401
        # Non-ASCII signature bytes (raw header): 401, never a 500 from
        # compare_digest on non-ASCII str.
        raw = c.get(
            "/v1/jobs/whatever",
            headers={"Authorization": b"Bearer v1." + b"a" * 32
                     + b".1.9999999999." + "é".encode("latin-1") * 43},
        )
        assert raw.status_code == 401


def test_expired_token_rejected_with_distinct_code(tmp_audio_dir):
    expired = issue_device_token(SECRET, 60, now=int(time.time()) - 3600)
    with device_client(tmp_audio_dir) as c:
        r = analyze(c, token=expired.token)
        assert r.status_code == 401
        assert r.json()["detail"]["code"] == "DEVICE_TOKEN_EXPIRED"
    # Forged AND expired: signature failure wins (no validity oracle).
    parts = expired.token.split(".")
    forged = ".".join(parts[:-1] + ["A" * 43])
    with pytest.raises(DeviceTokenError) as exc:
        verify_device_token(SECRET, forged)
    assert exc.value.code == "DEVICE_TOKEN_INVALID"
    # Expiry boundary: now == expires_at is expired.
    issued = issue_device_token(SECRET, 60, now=1_000_000)
    assert verify_device_token(SECRET, issued.token, now=1_000_059)
    with pytest.raises(DeviceTokenError):
        verify_device_token(SECRET, issued.token, now=1_000_060)


def test_no_token_and_dev_flag_do_not_open_device_mode(tmp_audio_dir):
    # Secret configured + dev flag left set: still closed without token.
    with device_client(tmp_audio_dir, allow_unauthenticated=True) as c:
        assert analyze(c).status_code == 401
        assert analyze(c, client_id="device-1").status_code == 401
        assert get_job(c, "x", client_id="device-1").status_code == 401


# -- impersonation: jobs -------------------------------------------------

def test_job_readable_only_by_owner_device(tmp_audio_dir):
    with device_client(tmp_audio_dir) as c:
        alice, bob = register(c), register(c)
        job_id = analyze(c, token=alice["device_token"]).json()["job_id"]
        wait_done(c, job_id, alice["device_token"])
        # Other device: 404 (existence not confirmed).
        assert get_job(c, job_id, token=bob["device_token"]).status_code == 404
        # Other device + spoofed X-Client-Id naming the victim: still 404,
        # identity comes from the token, never the header.
        assert get_job(
            c, job_id, token=bob["device_token"],
            client_id=alice["device_id"],
        ).status_code == 404
        # No credential at all.
        assert get_job(c, job_id, client_id=alice["device_id"]).status_code == 401
        # Owner still reads it, header noise notwithstanding.
        assert get_job(
            c, job_id, token=alice["device_token"], client_id=bob["device_id"]
        ).status_code == 200


def test_shared_token_cannot_impersonate_device(tmp_audio_dir):
    """Legacy shared token + X-Client-Id=<device id> is a DIFFERENT
    (legacy-namespaced) identity: no device-job read, no device quota."""
    with device_client(
        tmp_audio_dir, api_token="shared-dev-token",
        daily_quota_minutes=1.0,
    ) as c:
        alice = register(c)
        job_id = analyze(
            c, token=alice["device_token"], seconds=60.0
        ).json()["job_id"]
        wait_done(c, job_id, alice["device_token"])
        # Shared-token caller naming Alice's device id cannot read her job.
        assert get_job(
            c, job_id, shared="shared-dev-token",
            client_id=alice["device_id"],
        ).status_code == 404
        # Its submission spends its own legacy quota (normal priority,
        # fresh bucket), not Alice's exhausted one.
        legacy = analyze(
            c, shared="shared-dev-token",
            client_id=alice["device_id"], seconds=60.0,
        )
        assert legacy.status_code == 202
        assert legacy.json()["priority"] == "normal"
        assert legacy.json()["quota"]["used_minutes"] == 1.0
        # Alice's quota is untouched by that: her next job is over-quota
        # low priority (gradual queue, still accepted — never rejected).
        alice_next = analyze(c, token=alice["device_token"], seconds=60.0)
        assert alice_next.status_code == 202
        assert alice_next.json()["priority"] == "low"
        assert alice_next.json()["quota"]["used_minutes"] == 2.0


# -- impersonation: quota ------------------------------------------------

def test_quota_isolated_between_devices_and_header_spoof(tmp_audio_dir):
    with device_client(tmp_audio_dir, daily_quota_minutes=1.0) as c:
        alice, bob = register(c), register(c)
        first = analyze(c, token=alice["device_token"], seconds=60.0)
        assert first.json()["priority"] == "normal"
        # Alice exhausts her quota -> low priority, not rejection.
        second = analyze(c, token=alice["device_token"], seconds=60.0)
        assert second.status_code == 202
        assert second.json()["priority"] == "low"
        # Alice naming Bob in X-Client-Id still spends ALICE's quota.
        spoof = analyze(
            c, token=alice["device_token"],
            client_id=bob["device_id"], seconds=60.0,
        )
        assert spoof.json()["priority"] == "low"
        assert spoof.json()["quota"]["used_minutes"] == 3.0
        # Bob's quota is intact.
        bob_first = analyze(c, token=bob["device_token"], seconds=60.0)
        assert bob_first.json()["priority"] == "normal"
        assert bob_first.json()["quota"]["used_minutes"] == 1.0


def test_refund_targets_reservation_day():
    quota = DailyQuota(30.0)
    snapshot = quota.reserve("device:x", 60.0)
    # A refund stamped with another day must not mint today's minutes.
    quota.refund("device:x", 60.0, "2000-01-01")
    assert quota.snapshot("device:x").used_minutes == 1.0
    quota.refund("device:x", 60.0, snapshot.quota_day)
    assert quota.snapshot("device:x").used_minutes == 0.0


def test_legacy_token_starting_with_v1_still_works(tmp_audio_dir):
    with device_client(tmp_audio_dir, api_token="v1.shared-dev-token") as c:
        r = analyze(c, shared="v1.shared-dev-token", client_id="dev-1")
        assert r.status_code == 202


def test_token_ttl_capped(tmp_audio_dir):
    with pytest.raises(ValueError, match="366"):
        Settings(tmp_dir=tmp_audio_dir, device_token_secret=SECRET,
                 device_token_ttl_seconds=400 * 24 * 3600)


def test_verify_rejects_lifetime_over_366_days():
    # Correctly signed but minted under a larger TTL policy than the
    # system cap: verification must not honour it for years.
    issued = issue_device_token(
        SECRET, ttl_seconds=400 * 24 * 3600, now=1_700_000_000)
    with pytest.raises(DeviceTokenError) as exc:
        verify_device_token(SECRET, issued.token, now=1_700_000_100)
    assert exc.value.code == "DEVICE_TOKEN_INVALID"
    ok = issue_device_token(
        SECRET, ttl_seconds=366 * 24 * 3600, now=1_700_000_000)
    assert verify_device_token(SECRET, ok.token, now=1_700_000_100) == ok.device_id
