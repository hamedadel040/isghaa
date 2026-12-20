# SPDX-License-Identifier: AGPL-3.0-or-later
"""Client-IP resolution for per-IP rate limits behind a reverse proxy.

``X-Forwarded-For`` is attacker-controlled text, so it is honoured
ONLY when the direct TCP peer is an explicitly configured trusted
proxy (``ISGHAA_TRUSTED_PROXY_IPS``: IPs/CIDRs, empty by default =
trust nobody, exactly the previous behaviour). Even then the header
is not taken at face value: the chain is walked from the RIGHT and
the first entry that is not itself a trusted proxy is the client.
Entries a client prepended to spoof its address sit left of the real
client address the appending proxy added, so they are never reached.

Requirements on the deployment (docs/device-revocation-and-proxy.md):
the trusted proxy must APPEND the peer it saw to X-Forwarded-For
(nginx ``$proxy_add_x_forwarded_for``) or overwrite the header, and
uvicorn must run with ``--no-proxy-headers`` so it does not rewrite
``request.client.host`` from the header before this code sees it.
Any malformed/oversized chain is ignored whole (fall back to the
direct peer) rather than guessed at — for rate-limit bucketing.
Authorization is different: falling back to a trusted loopback
proxy peer would hand the metrics loopback gate to any remote
client who sends a malformed/oversized chain (the proxy appends
the real address, the whole header is then ignored, and the peer
looks local). ``resolve_client_ip_for_authorization`` therefore
fails closed (``None`` = origin unknown) when the peer is a
trusted proxy but no valid chain resolves the real client.
"""
from __future__ import annotations

import ipaddress

# A real chain is a handful of hops; anything longer is abuse or a
# broken proxy, and ignoring it costs only per-proxy bucketing.
_MAX_FORWARDED_ENTRIES = 16
_MAX_FORWARDED_CHARS = 1024

Network = ipaddress.IPv4Network | ipaddress.IPv6Network
Address = ipaddress.IPv4Address | ipaddress.IPv6Address


def _normalize(address: Address) -> Address:
    # ::ffff:1.2.3.4 and 1.2.3.4 are the same peer: one limiter
    # bucket and one trust decision, whichever form the stack reports.
    if isinstance(address, ipaddress.IPv6Address) and address.ipv4_mapped:
        return address.ipv4_mapped
    return address


def _normalize_network(network: Network) -> Network:
    # ::ffff:10.0.0.0/104 is the IPv4 10.0.0.0/8 in mapped form;
    # peers are normalised to IPv4 (_normalize), so the trust entry
    # must be too or a dual-stack proxy would never match it.
    if (
        isinstance(network, ipaddress.IPv6Network)
        and network.prefixlen >= 96
        and network.network_address.ipv4_mapped is not None
    ):
        return ipaddress.IPv4Network(
            (network.network_address.ipv4_mapped, network.prefixlen - 96)
        )
    return network


def parse_trusted_proxies(entries: tuple[str, ...]) -> tuple[Network, ...]:
    """Validate configured trusted proxies. Raises ValueError on any
    malformed entry and on a wildcard network: trusting every peer
    would make X-Forwarded-For fully spoofable, so it is refused at
    startup instead of silently disabling the IP limit. CIDRs must
    be network addresses (strict): ``10.0.0.5/8`` is refused rather
    than silently widened to trusting all of 10.0.0.0/8."""
    networks: list[Network] = []
    for entry in entries:
        raw = entry.strip()
        if not raw:
            continue
        try:
            network = ipaddress.ip_network(raw, strict=True)
        except ValueError:
            raise ValueError(
                f"invalid trusted proxy entry: {entry!r} "
                "(expected an IP or CIDR network address, "
                "e.g. 127.0.0.1 or 10.0.0.0/8)"
            ) from None
        if network.prefixlen == 0:
            raise ValueError(
                f"trusted proxy entry {entry!r} trusts every address; "
                "list the proxy IPs/CIDRs explicitly"
            )
        networks.append(_normalize_network(network))
    if len(networks) > 64:
        raise ValueError("too many trusted proxy entries (max 64)")
    # The wildcard ban must hold for the UNION, not just each entry:
    # 0.0.0.0/1 + 128.0.0.0/1 (or ::/1 + 8000::/1) trusts every peer
    # exactly like /0 and would make X-Forwarded-For fully spoofable.
    for version in (4, 6):
        same_version = [n for n in networks if n.version == version]
        if same_version and any(
            collapsed.prefixlen == 0
            for collapsed in ipaddress.collapse_addresses(same_version)
        ):
            raise ValueError(
                "trusted proxy entries together trust every "
                f"IPv{version} address; list the proxy IPs/CIDRs "
                "explicitly"
            )
    return tuple(networks)


def _parse_address(raw: str) -> Address | None:
    raw = raw.strip()
    # No ports, brackets, or zone ids in X-Forwarded-For: an entry
    # carrying them is malformed for this header, not a variant to
    # guess at (ipaddress would otherwise accept a zone id).
    if not raw or "%" in raw or "[" in raw or "]" in raw:
        return None
    try:
        return _normalize(ipaddress.ip_address(raw))
    except ValueError:
        return None


def _is_trusted(address: Address, networks: tuple[Network, ...]) -> bool:
    return any(
        address.version == network.version and address in network
        for network in networks
    )


def _forwarded_chain(
    x_forwarded_for: str | None,
) -> list[Address] | None:
    """Parsed X-Forwarded-For chain, or None when the header is
    absent, empty, oversized, over-long, or has any malformed
    entry (the whole chain is distrusted, never partially used)."""
    if not x_forwarded_for or len(x_forwarded_for) > _MAX_FORWARDED_CHARS:
        return None
    parts = x_forwarded_for.split(",")
    if len(parts) > _MAX_FORWARDED_ENTRIES:
        return None
    chain: list[Address] = []
    for part in parts:
        address = _parse_address(part)
        if address is None:
            return None
        chain.append(address)
    return chain


def _client_from_chain(
    chain: list[Address], trusted_proxies: tuple[Network, ...]
) -> str:
    for address in reversed(chain):
        if not _is_trusted(address, trusted_proxies):
            return str(address)
    # Every entry trusted: there is no untrusted boundary proving
    # where client-supplied entries end. A client whose own
    # address falls inside a trusted CIDR (VPC/CGNAT range) could
    # prepend a spoofed loopback entry and the appending proxy
    # would add the real address to its right, making the whole
    # chain "trusted" with a forged leftmost origin. The
    # rightmost entry is the one the direct peer appended (the
    # previous hop, or the client itself when it is the only
    # entry), so resolving to it can only tighten bucketing /
    # authorization, never grant a spoofed identity.
    return str(chain[-1])


def resolve_client_ip(
    peer: str | None,
    x_forwarded_for: str | None,
    trusted_proxies: tuple[Network, ...],
) -> str:
    """Rate-limit key for the client behind ``peer``.

    Untrusted (or unparseable, e.g. TestClient's "testclient") peer:
    the peer itself, header ignored entirely. Trusted peer: the
    rightmost untrusted X-Forwarded-For entry; if every entry is
    trusted, the rightmost entry (the one the peer appended —
    the leftmost may be a prepended spoof, see _client_from_chain);
    if the header is absent,
    empty, oversized, or has any malformed entry, the peer itself
    (conservative bucketing: everyone behind that proxy shares one
    bucket, which only ever tightens the limit).
    """
    peer_address = _parse_address(peer) if peer else None
    if peer_address is None:
        return peer or "unknown"
    if not trusted_proxies or not _is_trusted(peer_address, trusted_proxies):
        return str(peer_address)
    chain = _forwarded_chain(x_forwarded_for)
    if chain is None:
        return str(peer_address)
    return _client_from_chain(chain, trusted_proxies)


def resolve_client_ip_for_authorization(
    peer: str | None,
    x_forwarded_for: str | None,
    trusted_proxies: tuple[Network, ...],
) -> str | None:
    """Client IP for an authorization decision (the metrics
    loopback gate), or None when the origin cannot be established.

    Same chain walk as :func:`resolve_client_ip`, but the trusted-
    peer fallback is NOT the peer: a same-host trusted proxy is
    loopback, so falling back to it on an absent/malformed/
    oversized header would treat every remote client behind that
    proxy as local. Unknown origin must fail closed, so the
    caller sees None and denies. A direct (untrusted) peer is
    still itself, header ignored, exactly as for rate limits.
    """
    peer_address = _parse_address(peer) if peer else None
    if peer_address is None:
        return peer or None
    if not trusted_proxies or not _is_trusted(peer_address, trusted_proxies):
        return str(peer_address)
    chain = _forwarded_chain(x_forwarded_for)
    if chain is None:
        return None
    return _client_from_chain(chain, trusted_proxies)
