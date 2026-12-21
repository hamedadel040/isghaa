#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Real-user RLS isolation test for Isghaa Supabase (Auth + PostgREST).

Unlike tests/rls_isolation.sql (SQL role impersonation on staging),
this exercises the exact path the app uses: two REAL Auth users are
created through the Auth API with generated credentials, sign in with
email/password, and hit PostgREST with the public anon / publishable
key, so GoTrue-issued JWTs, PostgREST role switching and RLS are all
tested together across all 11 tables (current schema,
including migration 5 progress-sharing consent). It also checks
the anon role has no table access at all. Cleanup deletes the
sentinel rows, the throwaway family, and finally both generated
accounts themselves via public.delete_my_account(), then verifies
the generated passwords no longer sign in.

Safety gates (all required before any network call):
  * default is a dry run: validates configuration shape, prints the
    plan, touches no network;
  * a live run needs BOTH --run and
    ISGHAA_RLS_CONFIRM=run-real-user-rls in the environment;
  * configuration comes from environment variables only — never put
    the URL or key on the command line or in the repo. The test
    users' emails/passwords are generated in memory at run time,
    never printed, never stored;
  * the key must be the PUBLIC anon/publishable key: a service_role
    JWT, an sb_secret_ key, an expired anon JWT, a key for another
    project, or an unrecognised opaque key is rejected before any
    request, because service_role bypasses RLS and would make every
    check meaningless.

Prerequisite for a live run: email signups must be enabled AND
"Confirm email" must be OFF for the target project (prefer a
staging/test project mirroring the migrations; turning confirmation
off on a production project affects real signups too). If
confirmation is on, signup returns no session, the script fails
loudly with that diagnosis, and the unconfirmed generated users may
need manual deletion in the dashboard — they are searchable by the
run id printed at the start of the live run. CAPTCHA/bot protection
on signup likewise makes the script fail rather than bypass it.

Environment:
  ISGHAA_SUPABASE_URL          https://<project>.supabase.co
  ISGHAA_SUPABASE_ANON_KEY     anon / publishable key (public)
  ISGHAA_RLS_CONFIRM           run-real-user-rls (live runs only)
  ISGHAA_RLS_EMAIL_DOMAIN      optional; domain for the generated
                               test emails (default example.com,
                               which belongs to no real inbox)

Usage:
  python3 supabase/scripts/rls_real_users.py            # dry run
  ISGHAA_RLS_CONFIRM=run-real-user-rls \
    python3 supabase/scripts/rls_real_users.py --run    # live

Exit codes: 0 all checks passed (or dry run with valid config),
1 a check failed, 2 configuration/gate error (nothing was sent).

Output never contains passwords, tokens, the key, invite codes or
full email addresses. See supabase/RLS-REAL-USERS.md for the runbook.
This script has NOT been run against the live project yet; its unit
tests (supabase/tests/test_rls_real_users.py) use a fake transport.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

CONFIRM_VALUE = "run-real-user-rls"
REQUIRED_ENV = ("ISGHAA_SUPABASE_URL", "ISGHAA_SUPABASE_ANON_KEY")
DEFAULT_EMAIL_DOMAIN = "example.com"
TABLES = (
    "profiles",
    "families",
    "family_members",
    "member_progress",
    "ayah_marks",
    "reading_state",
    "sync_tombstones",
    "family_invites",
    "hifz_plan_state",
    "stats_daily",
    "family_progress_consents",
)
# Owner-only sync tables (migrations 1 + 4) and the sentinel row user
# A writes to each. The generated accounts are fresh, so fixed
# sentinel values cannot collide with real data.
MARK_A = {"surah": 114, "ayah": 6, "kind": "bookmark"}
MARK_B = {"surah": 114, "ayah": 5, "kind": "memorized"}
TOMBSTONE_KEY = "114:4:bookmark"
PLAN_A = {"v": "1", "probe": "rls-real-users"}
STATS_A = {
    "day": "2024-01-01", "kind": "session",
    "ayahs": 1, "event_count": 1, "minutes": 1,
}
STATS_B = {
    "day": "2024-01-02", "kind": "wird",
    "ayahs": 2, "event_count": 1, "minutes": 3,
}
_DOMAIN_RE = re.compile(
    r"^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$"
)


class ConfigError(Exception):
    """Configuration or safety-gate problem; nothing was sent."""


@dataclass
class Config:
    base_url: str
    anon_key: str
    email_domain: str = DEFAULT_EMAIL_DOMAIN

    @property
    def host(self) -> str:
        return urllib.parse.urlparse(self.base_url).hostname or "?"


@dataclass
class Check:
    name: str
    ok: bool
    detail: str = ""


@dataclass
class Credentials:
    email: str = field(repr=False)
    password: str = field(repr=False)


@dataclass
class Session:
    user_id: str
    access_token: str = field(repr=False)
    credentials: Credentials = field(repr=False)


def validate_public_key(key: str, host: str) -> None:
    """Reject privileged keys, mirroring SupabaseAuthConfig in Dart."""
    key = key.strip()
    if not (20 <= len(key) <= 4096) or any(c.isspace() for c in key):
        raise ConfigError("anon key has an implausible shape")
    if key.startswith("sb_secret_"):
        raise ConfigError(
            "sb_secret_ key supplied: that is a secret key, not the "
            "public anon/publishable key; refusing to run"
        )
    if key.startswith("sb_publishable_"):
        if len(key) < 30:
            raise ConfigError("publishable key looks truncated")
        return
    parts = key.split(".")
    if len(parts) != 3:
        raise ConfigError(
            "anon key is neither an sb_publishable_ key nor an anon "
            "JWT; refusing to guess whether an opaque key is public"
        )
    try:
        payload = parts[1] + "=" * (-len(parts[1]) % 4)
        decoded = json.loads(base64.urlsafe_b64decode(payload))
    except Exception:
        raise ConfigError("anon key looks like a malformed JWT")
    if not isinstance(decoded, dict) or decoded.get("role") != "anon":
        raise ConfigError(
            "key JWT role is not 'anon' (service_role bypasses RLS "
            "and must never be used here); refusing to run"
        )
    exp = decoded.get("exp")
    if isinstance(exp, (int, float)) and exp <= time.time():
        raise ConfigError("anon key JWT is expired")
    ref = decoded.get("ref")
    if (
        isinstance(ref, str)
        and ref
        and host.endswith(".supabase.co")
        and host.split(".")[0] != ref
    ):
        raise ConfigError("anon key belongs to a different project (ref)")


def load_config(env: dict) -> Config:
    missing = [name for name in REQUIRED_ENV if not env.get(name, "").strip()]
    if missing:
        raise ConfigError(
            "missing environment variables: " + ", ".join(missing)
            + " (set them in your shell session only; never commit "
            "them or pass them on the command line)"
        )
    raw_url = env["ISGHAA_SUPABASE_URL"].strip().rstrip("/")
    parsed = urllib.parse.urlparse(raw_url)
    local = parsed.hostname in ("localhost", "127.0.0.1")
    if (
        parsed.hostname is None
        or parsed.username
        or parsed.password
        or parsed.query
        or parsed.fragment
        or parsed.path not in ("", "/")
        or not (parsed.scheme == "https" or (parsed.scheme == "http" and local))
    ):
        raise ConfigError(
            "ISGHAA_SUPABASE_URL must be an https origin "
            "(http allowed for localhost only), with no path/query"
        )
    validate_public_key(env["ISGHAA_SUPABASE_ANON_KEY"], parsed.hostname)
    domain = (
        env.get("ISGHAA_RLS_EMAIL_DOMAIN", "").strip().lower()
        or DEFAULT_EMAIL_DOMAIN
    )
    if not _DOMAIN_RE.match(domain):
        raise ConfigError(
            "ISGHAA_RLS_EMAIL_DOMAIN must be a bare domain like "
            "example.com (no scheme, path, or @)"
        )
    return Config(
        base_url=raw_url,
        anon_key=env["ISGHAA_SUPABASE_ANON_KEY"].strip(),
        email_domain=domain,
    )


def generate_credentials(label: str, run_id: str, domain: str) -> Credentials:
    """Fresh throwaway credentials; the run id makes orphans findable
    in the dashboard without printing the full address here."""
    email = f"isghaa-rls-{label.lower()}-{run_id}@{domain}"
    # token_urlsafe alone may miss a character class a project
    # password policy requires; the suffix guarantees all four.
    password = secrets.token_urlsafe(32) + "Aa1!"
    return Credentials(email=email, password=password)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """Never follow redirects: a 3xx must not carry the apikey or a
    user JWT to another origin."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def urllib_transport(method, url, headers, body):
    """Default transport. Returns (status, parsed_json_or_None);
    status 0 means a transport-level failure (DNS/TLS/timeout)."""
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    for name, value in headers.items():
        request.add_header(name, value)
    opener = urllib.request.build_opener(_NoRedirect)
    try:
        with opener.open(request, timeout=20) as response:
            return response.status, _parse(response.read(1_000_000))
    except urllib.error.HTTPError as error:
        return error.code, _parse(error.read(1_000_000))
    except (urllib.error.URLError, TimeoutError, OSError):
        return 0, None


def _parse(raw: bytes):
    if not raw:
        return None
    try:
        return json.loads(raw.decode("utf-8", "replace"))
    except ValueError:
        return None


@dataclass
class Runner:
    config: Config
    transport: object
    run_id: str = field(default_factory=lambda: secrets.token_hex(6))
    checks: list = field(default_factory=list)
    # Sentinel rows to remove before the accounts themselves go.
    cleanup: list = field(default_factory=list)

    def record(self, name: str, ok: bool, detail: str = "") -> bool:
        self.checks.append(Check(name, bool(ok), detail))
        return bool(ok)

    def call(self, method, path, session=None, body=None, prefer=None):
        headers = {
            "apikey": self.config.anon_key,
            "Authorization": "Bearer "
            + (session.access_token if session else self.config.anon_key),
            "Content-Type": "application/json",
            "Accept": "application/json",
        }
        if prefer:
            headers["Prefer"] = prefer
        try:
            return self.transport(
                method, self.config.base_url + path, headers, body
            )
        except Exception:
            return 0, None

    def rows(self, session, path):
        status, payload = self.call("GET", path, session=session)
        return status, payload if isinstance(payload, list) else None

    # -- Auth ------------------------------------------------------
    def create_user(self, label: str):
        """Sign up a generated user, then sign in with its password.

        Returns a Session, or None after recording why not. A signup
        that returns no session means email confirmation is on (or
        the address was silently treated as already registered):
        the account may exist unconfirmed and cannot be deleted
        without a session, so the run id is the dashboard search
        key for manual removal.
        """
        credentials = generate_credentials(
            label, self.run_id, self.config.email_domain
        )
        status, payload = self.call(
            "POST",
            "/auth/v1/signup",
            body={
                "email": credentials.email,
                "password": credentials.password,
                "data": {
                    "display_name": f"RLS test {label}",
                    "locale": "ar",
                },
            },
        )
        if status == 429:
            self.record(
                f"create test user {label} via Auth signup", False,
                "HTTP 429: Auth rate limit; wait and re-run, do not "
                "retry in a loop",
            )
            return None
        if status not in (200, 201) or not isinstance(payload, dict):
            self.record(
                f"create test user {label} via Auth signup", False,
                f"HTTP {status}; check email signups are enabled, "
                "the password policy accepts a generated password, "
                "and no CAPTCHA/bot protection blocks signup",
            )
            return None
        signup_token = payload.get("access_token")
        user = payload.get("user") if isinstance(payload.get("user"), dict) else payload
        user_id = user.get("id") if isinstance(user, dict) else None
        self.record(f"create test user {label} via Auth signup", bool(user_id),
                    f"HTTP {status}")

        status, payload = self.call(
            "POST",
            "/auth/v1/token?grant_type=password",
            body={
                "email": credentials.email,
                "password": credentials.password,
            },
        )
        token = payload.get("access_token") if isinstance(payload, dict) else None
        user = payload.get("user") if isinstance(payload, dict) else None
        if status != 200 or not token or not isinstance(user, dict) or not user.get("id"):
            self.record(
                f"sign in test user {label}", False,
                f"HTTP {status}; the usual cause is 'Confirm email' "
                "being ON: signup created an unconfirmed user with "
                "no session. Run on a project with confirmation "
                "OFF (prefer staging), and delete any unconfirmed "
                f"generated user matching run id {self.run_id} in "
                "the dashboard",
            )
            return None
        self.record(f"sign in test user {label}", True)
        session = Session(
            user_id=user["id"], access_token=token,
            credentials=credentials,
        )
        if signup_token and signup_token != token:
            # Retire the signup session; tests use the sign-in one.
            ghost = Session(session.user_id, signup_token, credentials)
            self.call("POST", "/auth/v1/logout?scope=local", session=ghost)
        return session


def _is_empty(payload) -> bool:
    return isinstance(payload, list) and len(payload) == 0


def _one_row(payload) -> bool:
    return isinstance(payload, list) and len(payload) == 1


def run_checks(config: Config, transport) -> list:
    runner = Runner(config, transport)
    runner.record(
        f"generated test users for run {runner.run_id} "
        "(dashboard search key if cleanup ever leaves residue)",
        True,
    )
    sessions = {}
    try:
        for label in ("A", "B"):
            session = runner.create_user(label)
            if session is not None:
                sessions[label] = session
        if len(sessions) == 2:
            a, b = sessions["A"], sessions["B"]
            if runner.record(
                "users A and B are distinct accounts",
                a.user_id != b.user_id,
            ):
                _run_isolation(runner, a, b)
    except Exception as error:  # never skip cleanup on a surprise
        runner.record(
            "isolation run completed without internal error", False,
            f"{type(error).__name__} (details withheld; see checks above)",
        )
    finally:
        _cleanup(runner, sessions)
    return runner.checks


def _owner_sentinels(r: Runner, a: Session) -> None:
    """A writes one sentinel row to every owner-only sync table."""
    writes = (
        ("mark_a", "/rest/v1/ayah_marks", {"owner_id": a.user_id, **MARK_A}),
        ("reading_a", "/rest/v1/reading_state",
         {"owner_id": a.user_id, "last_surah": 114, "last_ayah": 6}),
        ("tombstone_a", "/rest/v1/sync_tombstones",
         {"owner_id": a.user_id, "entity": "ayah_mark",
          "entity_key": TOMBSTONE_KEY}),
        ("plan_a", "/rest/v1/hifz_plan_state",
         {"owner_id": a.user_id, "plan": PLAN_A}),
        ("stats_a", "/rest/v1/stats_daily",
         {"owner_id": a.user_id, **STATS_A}),
    )
    for kind, path, body in writes:
        status, payload = r.call(
            "POST", path, session=a, body=body,
            prefer="resolution=merge-duplicates,return=representation",
        )
        if r.record(
            f"user A upserts own sentinel in {path.rsplit('/', 1)[-1]}",
            status in (200, 201) and _one_row(payload),
            f"HTTP {status}",
        ):
            r.cleanup.append((kind, a))


def _outsider_owner_probes(r: Runner, a: Session, b: Session) -> None:
    """B must not read, update, delete, or forge A's owner rows."""
    # (table, row filter beyond owner, patch body, forge body)
    probes = (
        ("ayah_marks", f"&surah=eq.{MARK_A['surah']}&ayah=eq.{MARK_A['ayah']}",
         {"kind": "memorized"},
         {"owner_id": a.user_id, "surah": 114, "ayah": 3,
          "kind": "bookmark"}),
        ("reading_state", "", {"last_ayah": 5},
         {"owner_id": a.user_id, "last_surah": 1, "last_ayah": 1}),
        ("sync_tombstones", f"&entity_key=eq.{TOMBSTONE_KEY}",
         {"deleted_at": datetime.now(timezone.utc).isoformat()},
         {"owner_id": a.user_id, "entity": "ayah_mark",
          "entity_key": "114:3:bookmark"}),
        ("hifz_plan_state", "",
         {"plan": {"v": "1", "probe": "tampered"}},
         {"owner_id": a.user_id, "plan": {"v": "1", "probe": "forged"}}),
        ("stats_daily",
         f"&day=eq.{STATS_A['day']}&kind=eq.{STATS_A['kind']}",
         {"minutes": 999},
         {"owner_id": a.user_id, "day": "2024-01-03",
          "kind": "session", "ayahs": 1, "event_count": 1,
          "minutes": 1}),
    )
    for table, extra, patch, forge in probes:
        base = f"/rest/v1/{table}?owner_id=eq.{a.user_id}{extra}"
        status, rows = r.rows(b, base + "&select=owner_id")
        r.record(
            f"user B cannot read user A's {table}",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )
        status, payload = r.call(
            "PATCH", base, session=b, body=patch,
            prefer="return=representation",
        )
        r.record(
            f"user B update of user A's {table} affects zero rows",
            status == 200 and _is_empty(payload), f"HTTP {status}",
        )
        status, payload = r.call(
            "DELETE", base, session=b, prefer="return=representation"
        )
        r.record(
            f"user B delete of user A's {table} affects zero rows",
            status == 200 and _is_empty(payload), f"HTTP {status}",
        )
        status, _ = r.call(
            "POST", f"/rest/v1/{table}", session=b, body=forge,
            prefer="return=minimal",
        )
        r.record(
            f"user B cannot insert into {table} owned by user A",
            status in (401, 403), f"HTTP {status}",
        )

    # A's sentinels survived B's probes unchanged.
    checks = (
        ("ayah_marks",
         f"owner_id=eq.{a.user_id}&surah=eq.{MARK_A['surah']}"
         f"&ayah=eq.{MARK_A['ayah']}&select=kind",
         lambda row: row.get("kind") == MARK_A["kind"]),
        ("reading_state", f"owner_id=eq.{a.user_id}&select=last_ayah",
         lambda row: row.get("last_ayah") == 6),
        ("sync_tombstones",
         f"owner_id=eq.{a.user_id}&entity_key=eq.{TOMBSTONE_KEY}"
         "&select=entity_key",
         lambda row: row.get("entity_key") == TOMBSTONE_KEY),
        ("hifz_plan_state", f"owner_id=eq.{a.user_id}&select=plan",
         lambda row: row.get("plan") == PLAN_A),
        ("stats_daily",
         f"owner_id=eq.{a.user_id}&day=eq.{STATS_A['day']}"
         f"&kind=eq.{STATS_A['kind']}&select=minutes",
         lambda row: row.get("minutes") == STATS_A["minutes"]),
    )
    for table, query, intact in checks:
        status, rows = r.rows(a, f"/rest/v1/{table}?{query}")
        r.record(
            f"user A's {table} sentinel survived B's probes unchanged",
            status == 200 and _one_row(rows) and intact(rows[0]),
            f"HTTP {status}",
        )


def _run_isolation(r: Runner, a: Session, b: Session) -> None:
    # --- profiles: own row only -------------------------------------
    for label, me, other in (("A", a, b), ("B", b, a)):
        status, rows = r.rows(me, f"/rest/v1/profiles?id=eq.{me.user_id}&select=id")
        r.record(
            f"user {label} sees own profile (signup trigger row)",
            status == 200 and _one_row(rows), f"HTTP {status}",
        )
        status, rows = r.rows(
            me, f"/rest/v1/profiles?id=eq.{other.user_id}&select=id"
        )
        r.record(
            f"user {label} cannot see the other profile",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )
    status, payload = r.call(
        "PATCH", f"/rest/v1/profiles?id=eq.{a.user_id}", session=b,
        body={"display_name": "rls-probe"}, prefer="return=representation",
    )
    r.record(
        "user B cannot rename user A's profile",
        status == 200 and _is_empty(payload), f"HTTP {status}",
    )
    status, _ = r.call(
        "DELETE", f"/rest/v1/profiles?id=eq.{a.user_id}", session=b,
        prefer="return=representation",
    )
    r.record(
        "user B cannot delete user A's profile (no DELETE grant)",
        status in (401, 403), f"HTTP {status}",
    )
    status, _ = r.call(
        "POST", "/rest/v1/profiles", session=b,
        body={"id": a.user_id, "display_name": "rls-probe"},
        prefer="return=minimal",
    )
    r.record(
        "user B cannot insert a profile with user A's id",
        status in (401, 403), f"HTTP {status}",
    )

    # --- owner-only sync tables (migrations 1 + 4) ------------------
    _owner_sentinels(r, a)
    _outsider_owner_probes(r, a, b)

    # --- anon: no table access, no RPC access -----------------------
    for table in TABLES:
        status, _ = r.call("GET", f"/rest/v1/{table}?select=*&limit=1")
        r.record(
            f"anon has no SELECT on {table}",
            status in (401, 403),
            f"HTTP {status}"
            + (
                " (200 means an anon grant exists; RLS alone is "
                "filtering, which is weaker than the design)"
                if status == 200 else ""
            ),
        )
    status, _ = r.call(
        "POST", "/rest/v1/ayah_marks",
        body={"owner_id": a.user_id, "surah": 114, "ayah": 2,
              "kind": "bookmark"},
        prefer="return=minimal",
    )
    r.record("anon cannot insert an ayah mark",
             status in (401, 403), f"HTTP {status}")
    status, _ = r.call(
        "POST", "/rest/v1/rpc/create_family", body={"p_name": "anon probe"}
    )
    r.record("anon cannot call create_family",
             status in (401, 403, 404), f"HTTP {status}")

    # --- family: outsider sees nothing, invite links by consent -----
    status, _ = r.call(
        "POST", "/rest/v1/families", session=a,
        body={"name": "direct insert probe", "created_by": a.user_id},
        prefer="return=minimal",
    )
    r.record(
        "direct INSERT into families is denied (RPC only)",
        status in (401, 403), f"HTTP {status}",
    )
    status, payload = r.call(
        "POST", "/rest/v1/rpc/create_family", session=a,
        body={"p_name": "RLS real-user test family",
              "p_display_name": "RLS A"},
    )
    family_id = payload if isinstance(payload, str) else None
    if not r.record(
        "user A creates a family via create_family RPC",
        status == 200 and bool(family_id), f"HTTP {status}",
    ):
        return
    r.cleanup.append(("family", a, family_id))

    status, payload = r.call(
        "POST", "/rest/v1/family_members", session=a,
        body={"family_id": family_id, "profile_id": None,
              "role": "child", "display_name": "RLS managed child"},
        prefer="return=representation",
    )
    child_id = (
        payload[0].get("id")
        if _one_row(payload) and isinstance(payload[0], dict) else None
    )
    r.record(
        "guardian A adds a managed child seat",
        status in (200, 201) and bool(child_id), f"HTTP {status}",
    )
    if child_id:
        # Migration 5: no child progress summary without explicit
        # recorded consent, even from the guardian.
        status, _ = r.call(
            "POST", "/rest/v1/member_progress", session=a,
            body={"member_id": child_id, "memorized_ayahs": 1,
                  "wird_target_ayahs": 5, "points": 10},
            prefer="return=minimal",
        )
        r.record("managed child progress without consent is rejected",
                 status >= 400, f"HTTP {status}")
        status, _ = r.call(
            "POST", "/rest/v1/rpc/grant_progress_consent", session=a,
            body={"p_member_id": child_id, "p_consent_version": 1},
        )
        r.record("guardian A grants managed child progress consent",
                 status in (200, 204), f"HTTP {status}")
        status, _ = r.call(
            "POST", "/rest/v1/member_progress", session=a,
            body={"member_id": child_id, "memorized_ayahs": 1,
                  "wird_target_ayahs": 5, "points": 10},
            prefer="return=minimal",
        )
        r.record("guardian A sets managed child progress",
                 status in (200, 201), f"HTTP {status}")

    invite_code = secrets.token_hex(16)
    status, payload = r.call(
        "POST", "/rest/v1/family_invites", session=a,
        body={
            "family_id": family_id,
            "code_hash": hashlib.sha256(invite_code.encode()).hexdigest(),
            "role": "child",
            "created_by": a.user_id,
            "expires_at": (
                datetime.now(timezone.utc) + timedelta(days=1)
            ).isoformat(),
        },
        prefer="return=representation",
    )
    invite_id = (
        payload[0].get("id")
        if _one_row(payload) and isinstance(payload[0], dict) else None
    )
    r.record(
        "guardian A creates an invite (hash only)",
        status in (200, 201) and bool(invite_id), f"HTTP {status}",
    )

    for table, query in (
        ("families", f"id=eq.{family_id}&select=id"),
        ("family_members", f"family_id=eq.{family_id}&select=id"),
        ("family_invites", f"family_id=eq.{family_id}&select=id"),
    ):
        status, rows = r.rows(b, f"/rest/v1/{table}?{query}")
        r.record(
            f"outsider B cannot see {table} of A's family",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )
    if child_id:
        status, rows = r.rows(
            b, f"/rest/v1/member_progress?member_id=eq.{child_id}"
               "&select=member_id",
        )
        r.record(
            "outsider B cannot see managed child progress",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )
        status, rows = r.rows(
            b, f"/rest/v1/family_progress_consents"
               f"?member_id=eq.{child_id}&select=member_id",
        )
        r.record(
            "outsider B cannot see managed child consent",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )

    # Outsider write/delete/forge probes against the family.
    zero_row_probes = [
        ("rename A's family", "PATCH",
         f"/rest/v1/families?id=eq.{family_id}", {"name": "rls-probe"}),
        ("delete A's family", "DELETE",
         f"/rest/v1/families?id=eq.{family_id}", None),
    ]
    if child_id:
        zero_row_probes += [
            ("rename A's managed child", "PATCH",
             f"/rest/v1/family_members?id=eq.{child_id}",
             {"display_name": "rls-probe"}),
            ("delete A's managed child seat", "DELETE",
             f"/rest/v1/family_members?id=eq.{child_id}", None),
            ("change managed child progress", "PATCH",
             f"/rest/v1/member_progress?member_id=eq.{child_id}",
             {"points": 999}),
            ("delete managed child progress", "DELETE",
             f"/rest/v1/member_progress?member_id=eq.{child_id}", None),
        ]
    if invite_id:
        zero_row_probes += [
            ("extend A's invite", "PATCH",
             f"/rest/v1/family_invites?id=eq.{invite_id}",
             {"max_uses": 10}),
            ("delete A's invite", "DELETE",
             f"/rest/v1/family_invites?id=eq.{invite_id}", None),
        ]
    for name, method, path, body in zero_row_probes:
        status, payload = r.call(
            method, path, session=b, body=body,
            prefer="return=representation",
        )
        r.record(
            f"outsider B cannot {name} (zero rows)",
            status == 200 and _is_empty(payload), f"HTTP {status}",
        )
    forge_probes = [
        ("seat themselves in A's family without an invite",
         "/rest/v1/family_members",
         {"family_id": family_id, "profile_id": b.user_id,
          "role": "child", "display_name": "rls-probe"}),
        ("add a managed child to A's family",
         "/rest/v1/family_members",
         {"family_id": family_id, "profile_id": None,
          "role": "child", "display_name": "rls-probe"}),
        ("mint an invite for A's family",
         "/rest/v1/family_invites",
         {"family_id": family_id,
          "code_hash": hashlib.sha256(b"rls-probe").hexdigest(),
          "role": "guardian", "created_by": b.user_id,
          "expires_at": (
              datetime.now(timezone.utc) + timedelta(days=1)
          ).isoformat()}),
    ]
    if child_id:
        forge_probes.append((
            "write managed child progress", "/rest/v1/member_progress",
            {"member_id": child_id, "memorized_ayahs": 99},
        ))
    for name, path, body in forge_probes:
        status, _ = r.call(
            "POST", path, session=b, body=body, prefer="return=minimal"
        )
        r.record(
            f"outsider B cannot {name}",
            status in (401, 403), f"HTTP {status}",
        )

    status, _ = r.call(
        "POST", "/rest/v1/rpc/accept_family_invite", session=b,
        body={"p_code": "wrong-code-wrong-code"},
    )
    r.record("wrong invite code is rejected", status >= 400,
             f"HTTP {status}")

    status, payload = r.call(
        "POST", "/rest/v1/rpc/accept_family_invite", session=b,
        body={"p_code": invite_code, "p_display_name": "RLS B"},
    )
    b_seat = payload if isinstance(payload, str) else None
    if not r.record(
        "user B links by accepting the invite (consent path)",
        status == 200 and bool(b_seat), f"HTTP {status}",
    ):
        return
    status, _ = r.call(
        "POST", "/rest/v1/rpc/accept_family_invite", session=b,
        body={"p_code": invite_code},
    )
    r.record("consumed invite cannot be redeemed twice",
             status >= 400, f"HTTP {status}")

    status, rows = r.rows(
        b, f"/rest/v1/family_members?family_id=eq.{family_id}"
           "&select=id,profile_id",
    )
    r.record(
        "linked child B sees only own seat, not siblings",
        status == 200 and _one_row(rows)
        and rows[0].get("profile_id") == b.user_id,
        f"HTTP {status}",
    )
    status, rows = r.rows(
        b, f"/rest/v1/families?id=eq.{family_id}&select=id"
    )
    r.record(
        "linked child B sees the family row itself",
        status == 200 and _one_row(rows), f"HTTP {status}",
    )
    status, rows = r.rows(
        b, f"/rest/v1/family_invites?family_id=eq.{family_id}&select=id"
    )
    r.record(
        "linked child B cannot see family invites (guardian only)",
        status == 200 and _is_empty(rows), f"HTTP {status}",
    )
    if child_id:
        status, rows = r.rows(
            b, f"/rest/v1/member_progress?member_id=eq.{child_id}"
               "&select=member_id",
        )
        r.record(
            "linked child B cannot see sibling progress",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )
    for table in ("ayah_marks", "hifz_plan_state", "stats_daily"):
        status, rows = r.rows(
            b, f"/rest/v1/{table}?owner_id=eq.{a.user_id}&select=owner_id"
        )
        r.record(
            f"linked child B cannot see guardian A's private {table}",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )
    status, payload = r.call(
        "PATCH", f"/rest/v1/families?id=eq.{family_id}", session=b,
        body={"name": "rls-probe"}, prefer="return=representation",
    )
    r.record(
        "linked child B cannot rename the family (zero rows)",
        status == 200 and _is_empty(payload), f"HTTP {status}",
    )
    status, payload = r.call(
        "DELETE", f"/rest/v1/families?id=eq.{family_id}", session=b,
        prefer="return=representation",
    )
    r.record(
        "linked child B cannot delete the family (zero rows)",
        status == 200 and _is_empty(payload), f"HTTP {status}",
    )

    # B's own private rows stay private from guardian A.
    status, _ = r.call(
        "POST", "/rest/v1/ayah_marks", session=b,
        body={"owner_id": b.user_id, **MARK_B},
        prefer="resolution=merge-duplicates,return=minimal",
    )
    if r.record("user B upserts own ayah mark", status in (200, 201),
                f"HTTP {status}"):
        r.cleanup.append(("mark_b", b))
    status, _ = r.call(
        "POST", "/rest/v1/stats_daily", session=b,
        body={"owner_id": b.user_id, **STATS_B},
        prefer="resolution=merge-duplicates,return=minimal",
    )
    if r.record("user B upserts own stats_daily row",
                status in (200, 201), f"HTTP {status}"):
        r.cleanup.append(("stats_b", b))
    for table in ("ayah_marks", "stats_daily"):
        status, rows = r.rows(
            a, f"/rest/v1/{table}?owner_id=eq.{b.user_id}&select=owner_id"
        )
        r.record(
            f"guardian A cannot see linked child B's private {table}",
            status == 200 and _is_empty(rows), f"HTTP {status}",
        )

    # Points and wird target are guardian-controlled, even for the
    # seat owner; counts are self-reported. Sharing still needs the
    # seat holder's own consent first (migration 5): the guardian
    # cannot grant it for a linked seat.
    status, _ = r.call(
        "POST", "/rest/v1/member_progress", session=b,
        body={"member_id": b_seat, "memorized_ayahs": 2},
        prefer="return=minimal",
    )
    r.record("linked child progress without own consent is rejected",
             status >= 400, f"HTTP {status}")
    status, _ = r.call(
        "POST", "/rest/v1/rpc/grant_progress_consent", session=a,
        body={"p_member_id": b_seat, "p_consent_version": 1},
    )
    r.record("guardian A cannot grant consent for linked child B",
             status >= 400, f"HTTP {status}")
    status, _ = r.call(
        "POST", "/rest/v1/rpc/grant_progress_consent", session=b,
        body={"p_member_id": b_seat, "p_consent_version": 1},
    )
    r.record("linked child B grants own progress consent",
             status in (200, 204), f"HTTP {status}")
    status, _ = r.call(
        "POST", "/rest/v1/member_progress", session=b,
        body={"member_id": b_seat, "memorized_ayahs": 2},
        prefer="return=minimal",
    )
    r.record("linked child B reports own progress counts",
             status in (200, 201), f"HTTP {status}")
    for field_name, value in (("points", 999), ("wird_target_ayahs", 1)):
        status, _ = r.call(
            "PATCH", f"/rest/v1/member_progress?member_id=eq.{b_seat}",
            session=b, body={field_name: value},
            prefer="return=representation",
        )
        r.record(
            f"linked child B cannot set own {field_name}",
            status >= 400, f"HTTP {status}",
        )


_CLEANUP_DELETES = {
    # kind -> (path template, uses mark/stats sentinel of the owner)
    "reading_a": "/rest/v1/reading_state?owner_id=eq.{uid}",
    "plan_a": "/rest/v1/hifz_plan_state?owner_id=eq.{uid}",
    "tombstone_a": (
        "/rest/v1/sync_tombstones?owner_id=eq.{uid}"
        f"&entity_key=eq.{TOMBSTONE_KEY}"
    ),
}


def _cleanup(r: Runner, sessions: dict) -> None:
    """Delete sentinel rows/family, then both generated accounts.

    Every step is best-effort and reported: residue is a failure,
    never silently ignored. Account deletion cascades anything the
    row cleanup missed, and is verified by a sign-in that must now
    fail and a profile read with the old JWT that must be empty.
    """
    for item in reversed(r.cleanup):
        kind, session = item[0], item[1]
        try:
            if kind == "family":
                path = f"/rest/v1/families?id=eq.{item[2]}"
            elif kind in ("mark_a", "mark_b"):
                mark = MARK_A if kind == "mark_a" else MARK_B
                path = (
                    f"/rest/v1/ayah_marks?owner_id=eq.{session.user_id}"
                    f"&surah=eq.{mark['surah']}&ayah=eq.{mark['ayah']}"
                    f"&kind=eq.{mark['kind']}"
                )
            elif kind in ("stats_a", "stats_b"):
                stats = STATS_A if kind == "stats_a" else STATS_B
                path = (
                    f"/rest/v1/stats_daily?owner_id=eq.{session.user_id}"
                    f"&day=eq.{stats['day']}&kind=eq.{stats['kind']}"
                )
            elif kind in _CLEANUP_DELETES:
                path = _CLEANUP_DELETES[kind].format(uid=session.user_id)
            else:  # pragma: no cover - defensive
                continue
            status, payload = r.call(
                "DELETE", path, session=session,
                prefer="return=representation",
            )
            ok = status == 200 and _one_row(payload)
        except Exception:
            ok = False
        r.record(f"cleanup removes {kind}", ok)

    for label in ("B", "A"):
        session = sessions.get(label)
        if session is None:
            continue
        status, _ = r.call(
            "POST", "/rest/v1/rpc/delete_my_account", session=session,
            body={},
        )
        deleted = r.record(
            f"cleanup deletes generated account {label} "
            "(delete_my_account)",
            status in (200, 204),
            f"HTTP {status}; delete the generated user matching "
            f"run id {r.run_id} manually in the dashboard",
        )
        if not deleted:
            r.call("POST", "/auth/v1/logout?scope=local", session=session)
            continue
        status, _ = r.call(
            "POST", "/auth/v1/token?grant_type=password",
            body={
                "email": session.credentials.email,
                "password": session.credentials.password,
            },
        )
        r.record(
            f"generated password {label} no longer signs in",
            status in (400, 401, 403), f"HTTP {status}",
        )
        status, rows = r.rows(
            session,
            f"/rest/v1/profiles?id=eq.{session.user_id}&select=id",
        )
        r.record(
            f"deleted account {label}'s old JWT reads nothing",
            status in (401, 403)
            or (status == 200 and _is_empty(rows)),
            f"HTTP {status}",
        )


PLAN = """\
Dry run — no network touched. A live run would, in order:
  1. create two throwaway Auth users A and B with generated
     credentials (Auth signup, public anon/publishable key) and
     sign each in with its generated password;
  2. verify each sees only their own profile, and B cannot rename,
     delete, or forge A's profile;
  3. A writes sentinel rows to ayah_marks, reading_state,
     sync_tombstones, hifz_plan_state and stats_daily; B must not
     read, update, delete or forge any of them, and A's rows must
     survive unchanged;
  4. anon (public key only) must have no SELECT on any of the
     11 tables: {tables};
     and cannot insert a mark or call create_family;
  5. A creates a throwaway family via RPC (direct INSERT denied)
     + managed child (progress rejected before consent, accepted
     after the guardian grants it) + invite (hash only); outsider B
     sees none of it and cannot rename/delete/forge any part,
     the wrong invite code is rejected, B links only by accepting
     the invite, then sees only own seat/progress and never A's
     private rows or the invites (and A never sees B's private
     rows); B cannot set own points or wird target;
  6. cleanup deletes the family and sentinel rows, deletes both
     generated accounts via delete_my_account, and verifies the
     generated passwords no longer sign in.
Prerequisite: email signups enabled and 'Confirm email' OFF on the
target project (prefer staging). To run live: set the ISGHAA_*
environment variables documented in supabase/RLS-REAL-USERS.md,
then re-run with --run and ISGHAA_RLS_CONFIRM={confirm}.""".format(
    tables=", ".join(TABLES), confirm=CONFIRM_VALUE
)


def main(argv=None, env=None, transport=None, out=print) -> int:
    parser = argparse.ArgumentParser(
        description="Real-user RLS isolation test (dry run by default)."
    )
    parser.add_argument(
        "--run",
        action="store_true",
        help="actually contact Supabase (also needs ISGHAA_RLS_CONFIRM)",
    )
    args = parser.parse_args(argv)
    env = os.environ if env is None else env

    if not args.run:
        out(PLAN)
        try:
            config = load_config(env)
        except ConfigError as error:
            out(f"Configuration problem: {error}")
            out("Dry run only: nothing was sent.")
            return 2
        out(f"Configuration shape OK for host {config.host} "
            "(values not shown). Dry run only: nothing was sent.")
        return 0

    if env.get("ISGHAA_RLS_CONFIRM") != CONFIRM_VALUE:
        out(
            "Refusing live run: set ISGHAA_RLS_CONFIRM="
            f"{CONFIRM_VALUE} to confirm creating two throwaway "
            "Auth users on the configured project."
        )
        return 2
    try:
        config = load_config(env)
    except ConfigError as error:
        out(f"Configuration problem: {error}")
        return 2

    out(f"Live RLS real-user test against host {config.host} "
        "(two generated throwaway accounts, deleted in cleanup).")
    checks = run_checks(config, transport or urllib_transport)
    failed = 0
    for check in checks:
        mark = "ok  " if check.ok else "FAIL"
        if not check.ok:
            failed += 1
        suffix = f" — {check.detail}" if check.detail and not check.ok else ""
        out(f"[{mark}] {check.name}{suffix}")
    out(f"{len(checks) - failed}/{len(checks)} checks passed.")
    return 0 if failed == 0 and checks else 1


if __name__ == "__main__":
    sys.exit(main())
