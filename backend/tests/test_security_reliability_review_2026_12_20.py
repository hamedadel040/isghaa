# SPDX-License-Identifier: AGPL-3.0-or-later
"""Security/reliability specialist review (2026-12-20).

Defects pinned here, each proven against the pre-fix code:

1. An *unhandled* exception escaped as Starlette's bare
   ``500 Internal Server Error`` plain text — no uniform error
   envelope (docs/api-contract.md §7 promises it for every HTTP
   error, no exception) and none of the security headers §2
   promises on every response.
2. Credential guessing was unlimited: forged device/shared tokens
   on /v1/analyze + /v1/jobs/* and bad metrics tokens could be
   tried at full request rate forever (the submission/poll limits
   only run *after* successful authentication, and the metrics
   gate had no limit at all). Auth failures are now rate-limited
   per client IP, per surface.
3. The same secret value could be configured for two purposes
   (device-token HMAC secret == metrics token == legacy shared
   token): leaking the lowest-value copy (e.g. a Prometheus
   scrape config) then silently compromised the others — with
   the device secret an attacker mints tokens for arbitrary
   device ids, bypassing the registration limit entirely.
4. 401 responses from the device/shared-token surface carried no
   ``WWW-Authenticate`` challenge (RFC 9110 §15.5.19 requires it
   on 401); only the metrics gate sent one.
"""
import pytest
from fastapi.testclient import TestClient

import app.main as main_module
from app.config import Settings
from app.main import create_app

DEVICE_SECRET = "device-secret-for-review-0123456789abcdef"
METRICS_TOKEN = "metrics-token-for-review-0123456789abcde"
SHARED_TOKEN = "shared-token-for-review-0123456789abcdef"


def _client(tmp_audio_dir, **kw):
    kw.setdefault("device_token_secret", DEVICE_SECRET)
    app = create_app(Settings(tmp_dir=tmp_audio_dir, **kw))
    return app, TestClient(
        app, client=("127.0.0.1", 12345), raise_server_exceptions=False)


# -- 1. unhandled 500: envelope + security headers ---------------------

def test_unhandled_error_uniform_envelope_and_security_headers(
        tmp_audio_dir, monkeypatch):
    def boom(*args, **kwargs):
        raise RuntimeError("boom /secret/path token=hunter2value")

    monkeypatch.setattr(main_module, "issue_device_token", boom)
    app, client = _client(tmp_audio_dir)
    with client as c:
        response = c.post("/v1/devices/register")
    assert response.status_code == 500
    body = response.json()
    assert body["detail"]["code"] == "INTERNAL_ERROR"
    assert body["detail"]["message_ar"]
    assert body["detail"]["message_en"]
    # No exception text, path, or secret-shaped value leaks.
    assert "boom" not in response.text
    assert "hunter2value" not in response.text
    assert "/secret/path" not in response.text
    # §2 security headers apply to this response too.
    assert response.headers["x-content-type-options"] == "nosniff"
    assert response.headers["cache-control"] == "no-store"
    assert response.headers["referrer-policy"] == "no-referrer"
    # Counted once as a server error + one 5xx http hit.
    snapshot = app.state.metrics.snapshot()
    assert snapshot["errors"]["server"] == 1
    assert {"route": "register", "method": "POST",
            "status_class": "5xx", "count": 1} in snapshot["http_requests"]


# -- 2. auth-failure rate limits ----------------------------------------

def test_device_auth_failures_rate_limited_per_ip(tmp_audio_dir):
    _app, client = _client(
        tmp_audio_dir, trusted_proxy_ips=("127.0.0.1",))
    attacker = {"X-Forwarded-For": "203.0.113.9"}
    other = {"X-Forwarded-For": "198.51.100.7"}
    with client as c:
        token = c.post(
            "/v1/devices/register", headers=attacker).json()["device_token"]
        valid = {**attacker, "Authorization": f"Bearer {token}"}
        job_url = "/v1/jobs/" + "a" * 32
        # Successful authentication never consumes the failure
        # budget: 130 valid polls (under the 300/min poll limit)
        # leave guessing headroom untouched.
        for _ in range(130):
            assert c.get(job_url, headers=valid).status_code == 404
        bad = {**attacker, "Authorization": "Bearer forged-token-value"}
        for _ in range(120):
            assert c.get(job_url, headers=bad).status_code == 401
        # The 121st failure inside the minute is refused before
        # credential verification, with the uniform 429 shape.
        limited = c.get(job_url, headers=bad)
        assert limited.status_code == 429
        assert limited.json()["detail"]["code"] == "RATE_LIMITED"
        assert int(limited.headers["retry-after"]) >= 1
        # Even the correct token from the guessing IP waits out
        # the window (bounded NAT collateral, documented)…
        assert c.get(job_url, headers=valid).status_code == 429
        # …while the same token from another IP is unaffected,
        # and registration (its own surface/limit) still works.
        assert c.get(job_url, headers={
            **other, "Authorization": f"Bearer {token}"}
        ).status_code == 404
        assert c.post(
            "/v1/devices/register", headers=attacker).status_code == 201


def test_metrics_auth_failures_rate_limited_per_origin(tmp_audio_dir):
    _app, client = _client(
        tmp_audio_dir, metrics_token=METRICS_TOKEN,
        trusted_proxy_ips=("127.0.0.1",))
    attacker = {"X-Forwarded-For": "203.0.113.9",
                "Authorization": "Bearer wrong-metrics-token"}
    with client as c:
        for _ in range(60):
            assert c.get("/metrics", headers=attacker).status_code == 401
        limited = c.get("/metrics", headers=attacker)
        assert limited.status_code == 429
        assert limited.json()["detail"]["code"] == "RATE_LIMITED"
        assert int(limited.headers["retry-after"]) >= 1
        # Correct token from the guessing origin waits…
        assert c.get("/metrics", headers={
            "X-Forwarded-For": "203.0.113.9",
            "Authorization": f"Bearer {METRICS_TOKEN}",
        }).status_code == 429
        # …a scraper on another origin reads metrics normally.
        assert c.get("/metrics", headers={
            "X-Forwarded-For": "198.51.100.7",
            "Authorization": f"Bearer {METRICS_TOKEN}",
        }).status_code == 200


# -- 3. secret reuse across purposes -------------------------------------

def test_secret_reuse_across_purposes_rejected(tmp_audio_dir):
    same = "one-secret-reused-everywhere-0123456789"
    for kwargs in (
        {"device_token_secret": same, "metrics_token": same},
        {"device_token_secret": same, "api_token": same},
        {"api_token": same, "metrics_token": same},
    ):
        with pytest.raises(ValueError, match="distinct"):
            Settings(tmp_dir=tmp_audio_dir, **kwargs)
    # Distinct values for the three purposes remain valid.
    Settings(
        tmp_dir=tmp_audio_dir,
        device_token_secret=DEVICE_SECRET,
        metrics_token=METRICS_TOKEN,
        api_token=SHARED_TOKEN,
    )


# -- 4. WWW-Authenticate on 401 -------------------------------------------

def test_www_authenticate_challenge_on_401(tmp_audio_dir):
    _app, client = _client(tmp_audio_dir, api_token=SHARED_TOKEN)
    with client as c:
        missing = c.post("/v1/analyze")
        assert missing.status_code == 401
        assert missing.headers["www-authenticate"].startswith("Bearer")
        forged = c.get(
            "/v1/jobs/" + "b" * 32,
            headers={"Authorization": "Bearer v1.forged.token.value.x"})
        assert forged.status_code == 401
        assert forged.headers["www-authenticate"].startswith("Bearer")
        # A 422 (valid shared token, malformed X-Client-Id) is not
        # an authentication challenge and must not carry one.
        bad_client_id = c.get(
            "/v1/jobs/" + "b" * 32,
            headers={"Authorization": f"Bearer {SHARED_TOKEN}",
                     "X-Client-Id": "bad id!"})
        assert bad_client_id.status_code == 422
        assert "www-authenticate" not in bad_client_id.headers
