# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local alert check: poll /admin/monitor.json, print, exit by severity.

For a deployment without Prometheus: run from cron or a systemd
timer on the same box. It sends nothing anywhere — the only
network call is the GET to the backend being checked, loopback
by default. A remote URL requires ``--allow-remote`` *and* https,
because the metrics token (read from ``ISGHAA_METRICS_TOKEN``,
never printed, never taken as a CLI argument where ``ps`` would
show it) travels in the Authorization header.

Exit codes: 0 = ok/notice, 1 = warning, 2 = critical,
3 = unreachable / malformed / unknown state (never silently ok).
Alert state itself is computed by the backend (app/alerts.py)
over its rolling window; this script only reports it, so a
single run right after startup may show counter checks still
``warming_up`` — overall then reads ``warming_up`` and this
script exits 3 (unknown yet), never green. Poll at most every
~5 minutes: the evaluator samples on poll, and a much longer
gap leaves the counter window without an anchor.
"""
from __future__ import annotations

import argparse
import ipaddress
import json
import math
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

EXIT_BY_OVERALL = {
    "ok": 0, "notice": 0, "warning": 1, "critical": 2,
    # Counter window too short to judge: unknown, not ok.
    "warming_up": 3,
}
EXIT_UNKNOWN = 3


def validate_url(url: str, *, allow_remote: bool) -> str:
    """Return the monitor.json URL or raise ValueError.

    Accepts a base URL (``http://127.0.0.1:8000``) or the full
    ``.../admin/monitor.json`` path. Loopback http is fine (same
    box); anything else needs --allow-remote and https so the
    metrics token is never sent in cleartext to another host.
    """
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError(f"invalid URL: {url!r}")
    if parsed.username or parsed.password:
        raise ValueError("URL must not embed credentials")
    host = parsed.hostname
    is_loopback = host.rstrip(".") == "localhost"
    if not is_loopback:
        try:
            address = ipaddress.ip_address(host)
        except ValueError:
            is_loopback = False
        else:
            # Same normalisation as the server-side gate
            # (app/monitor.py): ::ffff:127.0.0.1 is loopback even
            # though IPv6Address.is_loopback is False for it.
            if isinstance(address, ipaddress.IPv6Address) \
                    and address.ipv4_mapped is not None:
                address = address.ipv4_mapped
            is_loopback = address.is_loopback
    if not is_loopback:
        if not allow_remote:
            raise ValueError(
                "non-loopback URL requires --allow-remote "
                "(the metrics token would leave this box)")
        if parsed.scheme != "https":
            raise ValueError("remote URL must be https")
    path = parsed.path.rstrip("/")
    if not path.endswith("/admin/monitor.json"):
        path = f"{path}/admin/monitor.json"
    return urllib.parse.urlunparse(
        (parsed.scheme, parsed.netloc, path, "", "", ""))


def evaluate_payload(payload: object) -> tuple[int, list[str]]:
    """(exit_code, report lines) for a monitor.json payload.

    Anything unexpected — missing alerts block, unknown overall,
    malformed active entries — is exit 3, never ok: a checker
    that goes green on garbage is worse than no checker.
    """
    if not isinstance(payload, dict):
        return EXIT_UNKNOWN, ["UNKNOWN: payload is not a JSON object"]
    alerts = payload.get("alerts")
    if not isinstance(alerts, dict):
        return EXIT_UNKNOWN, [
            "UNKNOWN: no alerts block (old backend or metrics off?)"]
    overall = alerts.get("overall")
    if overall not in EXIT_BY_OVERALL:
        return EXIT_UNKNOWN, [f"UNKNOWN: overall={overall!r}"]
    active = alerts.get("active")
    if not isinstance(active, list):
        return EXIT_UNKNOWN, ["UNKNOWN: alerts.active is not a list"]
    model = payload.get("model")
    if model is not None and not isinstance(model, dict):
        return EXIT_UNKNOWN, ["UNKNOWN: model block is not an object"]
    lines = [
        f"overall={overall} "
        f"window_span_seconds={alerts.get('window_span_seconds')} "
        f"is_fake_model="
        f"{model.get('is_fake') if isinstance(model, dict) else None}"
    ]
    # Severity rank for the consistency check below; an active
    # entry is by contract notice/warning/critical with a string
    # code. Anything else is a malformed/foreign payload: exit 3,
    # never a traceback (exit 1 reads as "warning" to cron) and
    # never green.
    # warming_up ranks below notice: the backend only reports it
    # as overall when nothing is active, so an active entry beside
    # it is a contradiction (foreign/malformed payload).
    rank = {"ok": 0, "warming_up": 0, "notice": 1,
            "warning": 2, "critical": 3}
    for entry in active:
        if not isinstance(entry, dict) \
                or not isinstance(entry.get("code"), str) \
                or entry.get("status") not in (
                    "notice", "warning", "critical"):
            return EXIT_UNKNOWN, lines + [
                f"UNKNOWN: malformed active entry {entry!r}"]
        if rank[entry["status"]] > rank[overall]:
            # overall hiding a worse active alert is not a state
            # this backend produces; do not report it as the
            # milder overall (least of all as ok).
            return EXIT_UNKNOWN, lines + [
                f"UNKNOWN: overall={overall} contradicts active "
                f"{entry['status']} {entry['code']}"]
        lines.append(
            f"{entry['status'].upper()}: {entry['code']} "
            f"value={entry.get('value')} "
            f"threshold={entry.get('threshold')}")
    checks = alerts.get("checks")
    if isinstance(checks, list):
        warming = [c.get("code") for c in checks
                   if isinstance(c, dict)
                   and c.get("status") == "warming_up"]
        if warming:
            lines.append(
                "warming_up (counter window too short yet): "
                + ", ".join(str(c) for c in warming))
    return EXIT_BY_OVERALL[overall], lines


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """monitor.json must answer directly: following a redirect
    could carry the metrics token to a host the operator never
    approved (and a login-page redirect is not a payload)."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def fetch_payload(url: str, *, token: str | None,
                  timeout_seconds: float) -> object:
    request = urllib.request.Request(url, method="GET")
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    # No proxies: a loopback check must never route via env proxy
    # settings, and a remote check is explicit already.
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({}), _NoRedirect())
    with opener.open(request, timeout=timeout_seconds) as response:
        body = response.read(1_000_000)
    return json.loads(body.decode("utf-8"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--url", default="http://127.0.0.1:8000",
        help="backend base URL or full /admin/monitor.json URL "
             "(default loopback :8000)")
    parser.add_argument("--allow-remote", action="store_true",
                        help="allow a non-loopback https URL")
    parser.add_argument("--timeout", type=float, default=5.0)
    args = parser.parse_args(argv)
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be positive and finite")
    try:
        url = validate_url(args.url, allow_remote=args.allow_remote)
    except ValueError as exc:
        print(f"UNKNOWN: {exc}", file=sys.stderr)
        return EXIT_UNKNOWN
    token = os.getenv("ISGHAA_METRICS_TOKEN") or None
    try:
        payload = fetch_payload(
            url, token=token, timeout_seconds=args.timeout)
    except (urllib.error.URLError, TimeoutError, ValueError,
            OSError) as exc:
        # Type only: the message can carry the URL; never the token,
        # but keep stderr minimal for journald anyway.
        print(f"UNKNOWN: cannot read monitor payload "
              f"({type(exc).__name__})", file=sys.stderr)
        return EXIT_UNKNOWN
    code, lines = evaluate_payload(payload)
    for line in lines:
        print(line)
    return code


if __name__ == "__main__":
    raise SystemExit(main())
