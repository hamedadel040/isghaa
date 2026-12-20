# SPDX-License-Identifier: AGPL-3.0-or-later
"""Anonymous device identity: server-issued, HMAC-signed device tokens.

No accounts and no personal data: registration mints a random device id
and returns a stateless bearer token

    v1.<device_id>.<issued_at>.<expires_at>.<signature>

where ``signature`` is base64url(HMAC-SHA256(secret, "v1.<device_id>.
<issued_at>.<expires_at>")) and the secret comes from the environment
(``ISGHAA_DEVICE_TOKEN_SECRET``), never from code or the repo.

The identity used for quota and job ownership is derived ONLY from a
verified token (``device:<device_id>``); a client-supplied
``X-Client-Id`` can never select or impersonate a device identity.
Tokens themselves stay stateless; individual revocation is a separate
deny-list checked after verification (app/device_revocation.py,
administered with scripts/revoke_device.py), and rotating the secret
remains the nuclear option that invalidates every outstanding token.
A lost token likewise means a fresh identity — old jobs stay
unreadable, which is the safe failure.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import re
import secrets
import time
from dataclasses import dataclass

TOKEN_PREFIX = "v1."
_DEVICE_ID_RE = re.compile(r"^[0-9a-f]{32}$")  # secrets.token_hex(16)
_SIGNATURE_RE = re.compile(r"^[A-Za-z0-9_-]{43}$")  # b64url(HMAC-SHA256)
_TIMESTAMP_RE = re.compile(r"^[0-9]{1,12}$")
# Tolerate small clock skew between issuer/verifier instances.
_MAX_FUTURE_SKEW_SECONDS = 60


class DeviceTokenError(Exception):
    """Verification failure; ``code`` is safe to expose to clients."""

    def __init__(self, code: str) -> None:
        super().__init__(code)
        self.code = code  # DEVICE_TOKEN_INVALID | DEVICE_TOKEN_EXPIRED


@dataclass(frozen=True)
class IssuedDeviceToken:
    device_id: str
    token: str
    issued_at: int  # unix seconds
    expires_at: int  # unix seconds

    @property
    def identity(self) -> str:
        return device_identity(self.device_id)


def device_identity(device_id: str) -> str:
    """Namespaced internal identity; legacy client ids live under a
    different prefix, so the shared-token path can never collide with
    (or impersonate) a device identity."""
    return f"device:{device_id}"


def _sign(secret: str, payload: str) -> str:
    digest = hmac.new(
        secret.encode("utf-8"), payload.encode("ascii"), hashlib.sha256
    ).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")


def issue_device_token(
    secret: str, ttl_seconds: int, *, now: int | None = None
) -> IssuedDeviceToken:
    """Mint a fresh anonymous device identity. The device id is always
    server-generated: a client can never claim an existing id."""
    issued_at = int(time.time()) if now is None else now
    expires_at = issued_at + ttl_seconds
    device_id = secrets.token_hex(16)  # 128 bits of entropy
    payload = f"v1.{device_id}.{issued_at}.{expires_at}"
    return IssuedDeviceToken(
        device_id=device_id,
        token=f"{payload}.{_sign(secret, payload)}",
        issued_at=issued_at,
        expires_at=expires_at,
    )


def verify_device_token(
    secret: str, token: str, *, now: int | None = None
) -> str:
    """Return the device_id for a valid token, else raise
    :class:`DeviceTokenError`. Signature is checked (constant-time)
    before expiry, so a forged token learns nothing about validity
    windows."""
    parts = token.split(".")
    if len(parts) != 5 or parts[0] != "v1":
        raise DeviceTokenError("DEVICE_TOKEN_INVALID")
    _, device_id, issued_raw, expires_raw, signature = parts
    # Strict shapes first: also keeps compare_digest on pure ASCII
    # (it raises TypeError on non-ASCII str) and int() away from
    # signs/underscores/huge digit strings.
    if (
        not _DEVICE_ID_RE.match(device_id)
        or not _SIGNATURE_RE.match(signature)
        or not _TIMESTAMP_RE.match(issued_raw)
        or not _TIMESTAMP_RE.match(expires_raw)
    ):
        raise DeviceTokenError("DEVICE_TOKEN_INVALID")
    issued_at = int(issued_raw)
    expires_at = int(expires_raw)
    if expires_at <= issued_at:
        raise DeviceTokenError("DEVICE_TOKEN_INVALID")
    # Lifetime ceiling mirrors the config cap (366 days) and the
    # app's parse cap: a token minted under an older/larger TTL
    # policy (or by a misconfigured issuer sharing the secret)
    # must not outlive the maximum the system ever intends.
    if expires_at - issued_at > 366 * 24 * 3600:
        raise DeviceTokenError("DEVICE_TOKEN_INVALID")
    payload = f"v1.{device_id}.{issued_at}.{expires_at}"
    if not hmac.compare_digest(signature, _sign(secret, payload)):
        raise DeviceTokenError("DEVICE_TOKEN_INVALID")
    current = int(time.time()) if now is None else now
    if issued_at > current + _MAX_FUTURE_SKEW_SECONDS:
        raise DeviceTokenError("DEVICE_TOKEN_INVALID")
    if current >= expires_at:
        raise DeviceTokenError("DEVICE_TOKEN_EXPIRED")
    return device_id
