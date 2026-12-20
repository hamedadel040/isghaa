# SPDX-License-Identifier: AGPL-3.0-or-later
"""Review ah: an all-trusted X-Forwarded-For chain must not let a
client whose own address falls inside a trusted CIDR prepend a
spoofed loopback entry and inherit it.

The appending proxy adds the address it actually saw at the RIGHT
end of the chain. When every entry is trusted there is no
untrusted boundary proving where client-supplied entries end, so
the leftmost entry is exactly the attacker-controlled part. The
rightmost entry is the one the direct peer proxy appended (the
previous hop or the client itself): bucketing/authorizing by it
can only tighten, never grant a spoofed identity.
"""
from app.client_ip import (
    parse_trusted_proxies,
    resolve_client_ip,
    resolve_client_ip_for_authorization,
)

# Same-host proxy plus a trusted private range that also contains
# real clients (VPC / CGNAT-style deployment).
TRUSTED = parse_trusted_proxies(("127.0.0.1", "10.0.0.0/8"))


def test_all_trusted_chain_does_not_return_prepended_loopback():
    # Attacker at 10.1.2.3 sends XFF: 127.0.0.1; the proxy appends
    # the real peer. Authorization must not see loopback.
    resolved = resolve_client_ip_for_authorization(
        "127.0.0.1", "127.0.0.1, 10.1.2.3", TRUSTED)
    assert resolved == "10.1.2.3"


def test_all_trusted_chain_rate_limit_bucket_is_not_spoofable():
    # Rotating prepended trusted-range entries must not rotate the
    # rate-limit bucket away from the appended real address.
    for spoof in ("10.9.9.9", "10.8.8.8", "127.0.0.1"):
        assert resolve_client_ip(
            "127.0.0.1", f"{spoof}, 10.1.2.3", TRUSTED) == "10.1.2.3"


def test_single_entry_chain_still_resolves_to_that_client():
    # One entry means the proxy appended the client it saw (or
    # overwrote the header): a genuinely local client still works.
    trusted = parse_trusted_proxies(("127.0.0.1",))
    assert resolve_client_ip_for_authorization(
        "127.0.0.1", "127.0.0.1", trusted) == "127.0.0.1"
    assert resolve_client_ip(
        "127.0.0.1", "127.0.0.1", trusted) == "127.0.0.1"


def test_rightmost_untrusted_still_wins():
    assert resolve_client_ip_for_authorization(
        "127.0.0.1", "127.0.0.1, 203.0.113.9, 10.0.0.5",
        TRUSTED) == "203.0.113.9"
