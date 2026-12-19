#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Real-user RLS isolation test for Isghaa Supabase (Auth + PostgREST).

Unlike tests/rls_isolation.sql (SQL role impersonation on staging),
this exercises the exact path the app uses: two REAL Auth users sign
in with email/password and hit PostgREST with the public anon /
publishable key, so GoTrue-issued JWTs, PostgREST role switching and
RLS are all tested together. It also checks the anon role has no
table access at all.

Safety gates (all required before any network call):
  * default is a dry run: prints the plan, touches no network;
  * a live run needs BOTH --run and
    ISGHAA_RLS_CONFIRM=run-real-user-rls in the environment;
  * configuration comes from environment variables only — never put
    the URL, key, emails or passwords on the command line or in the
    repo;
  * the key must be the PUBLIC anon/publishable key: a service_role
    JWT or an sb_secret_ key is rejected before any request, because
    service_role bypasses RLS and would make every check meaningless;
  * the two accounts must be DEDICATED test accounts created manually
    by the project owner (dashboard -> Authentication -> Add user,
    email confirmed). This script never signs anyone up, never uses
    service_role, and never deletes the accounts. It writes sentinel
    rows (one ayah mark, reading state, tombstone, one throwaway
    family + invite) and deletes them again in cleanup, so run it
    only on accounts whose data is disposable test data.

Environment:
  ISGHAA_SUPABASE_URL          https://<project>.supabase.co
  ISGHAA_SUPABASE_ANON_KEY     anon / publishable key (public)
  ISGHAA_RLS_USER_A_EMAIL      dedicated test account A
  ISGHAA_RLS_USER_A_PASSWORD
  ISGHAA_RLS_USER_B_EMAIL      dedicated test account B
  ISGHAA_RLS_USER_B_PASSWORD
  ISGHAA_RLS_CONFIRM           run-real-user-rls (live runs only)

Usage:
  python3 supabase/scripts/rls_real_users.py            # dry run
  ISGHAA_RLS_CONFIRM=run-real-user-rls \
    python3 supabase/scripts/rls_real_users.py --run    # live

Exit codes: 0 all checks passed (or dry run), 1 a check failed,
2 configuration/gate error (nothing was sent).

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
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

CONFIRM_VALUE = "run-real-user-rls"
TABLES = (
    "profiles",
    "families",
    "family_members",
    "member_progress",
    "ayah_marks",
    "reading_state",
    "sync_tombstones",
    "family_invites",
)
# Sentinel rows written to the dedicated test accounts and removed in
# cleanup. Surah 114 ayah 6/5 bookmark/memorized, far from typical use.
MARK_A = {"surah": 114, "ayah": 6, "kind": "bookmark"}
MARK_B = {"surah": 114, "ayah": 5, "kind": "memorized"}
TOMBSTONE_KEY = "114:4:bookmark"


class ConfigError(Exception):
    """Configuration or safety-gate problem; nothing was sent."""


@dataclass
class Config:
    base_url: str
    anon_key: str
    email_a: str
    password_a: str
    email_b: str
    password_b: str

    @property
    def host(self) -> str:
        return urllib.parse.urlparse(self.base_url).hostname or "?"


@dataclass
class Check:
    name: str
    ok: bool
    detail: str = ""


@dataclass
class Session:
    user_id: str
    access_token: str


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
        return  # opaque key (proxy / self-hosted), not a known secret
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
    ref = decoded.get("ref")
    if (
        isinstance(ref, str)
        and ref
        and host.endswith(".supabase.co")
        and host.split(".")[0] != ref
    ):
        raise ConfigError("anon key belongs to a different project (ref)")


def load_config(env: dict) -> Config:
    required = (
        "ISGHAA_SUPABASE_URL",
        "ISGHAA_SUPABASE_ANON_KEY",
        "ISGHAA_RLS_USER_A_EMAIL",
        "ISGHAA_RLS_USER_A_PASSWORD",
        "ISGHAA_RLS_USER_B_EMAIL",
        "ISGHAA_RLS_USER_B_PASSWORD",
    )
    missing = [name for name in required if not env.get(name, "").strip()]
    if missing:
        raise ConfigError("missing environment variables: " + ", ".join(missing))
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
    email_a = env["ISGHAA_RLS_USER_A_EMAIL"].strip()
    email_b = env["ISGHAA_RLS_USER_B_EMAIL"].strip()
    if email_a.lower() == email_b.lower():
        raise ConfigError("test users A and B must be different accounts")
    return Config(
        base_url=raw_url,
        anon_key=env["ISGHAA_SUPABASE_ANON_KEY"].strip(),
        email_a=email_a,
        password_a=env["ISGHAA_RLS_USER_A_PASSWORD"],
        email_b=email_b,
        password_b=env["ISGHAA_RLS_USER_B_PASSWORD"],
    )


def urllib_transport(method, url, headers, body):
    """Default transport. Returns (status, parsed_json_or_None)."""
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    for name, value in headers.items():
        request.add_header(name, value)
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            raw = response.read()
            return response.status, _parse(raw)
    except urllib.error.HTTPError as error:
        return error.code, _parse(error.read())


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
    checks: list = field(default_factory=list)
    # Resources to remove in cleanup, best effort, newest last.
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
        return self.transport(
            method, self.config.base_url + path, headers, body
        )

    def sign_in(self, label, email, password):
        status, payload = self.call(
            "POST",
            "/auth/v1/token?grant_type=password",
            body={"email": email, "password": password},
        )
        user = payload.get("user") if isinstance(payload, dict) else None
        token = payload.get("access_token") if isinstance(payload, dict) else None
        if status != 200 or not token or not isinstance(user, dict) or not user.get("id"):
            self.record(
                f"sign in user {label}",
                False,
                f"HTTP {status}; check the dedicated account exists, "
                "is email-confirmed, and the password env var is right",
            )
            return None
        self.record(f"sign in user {label}", True)
        return Session(user_id=user["id"], access_token=token)

    def rows(self, session, path):
        status, payload = self.call("GET", path, session=session)
        return status, payload if isinstance(payload, list) else None


def _is_empty(payload) -> bool:
    return isinstance(payload, list) and len(payload) == 0


def run_checks(config: Config, transport) -> list:
    runner = Runner(config, transport)
    a = runner.sign_in("A", config.email_a, config.password_a)
    b = runner.sign_in("B", config.email_b, config.password_b)
    if a is None or b is None:
        return runner.checks
    if not runner.record(
        "users A and B are distinct accounts", a.user_id != b.user_id
    ):
        return runner.checks

    try:
        _run_isolation(runner, a, b)
    finally:
        _cleanup(runner, a, b)
        for label, session in (("A", a), ("B", b)):
            try:
                runner.call(
                    "POST", "/auth/v1/logout?scope=local", session=session
                )
            except Exception:
                pass  # best effort; token expiry bounds the residue
    return runner.checks


def _run_isolation(r: Runner, a: Session, b: Session) -> None:
    # --- profiles: own row only -------------------------------------
    for label, me, other in (("A", a, b), ("B", b, a)):
        status, rows = r.rows(me, f"/rest/v1/profiles?id=eq.{me.user_id}&select=id")
        r.record(
            f"user {label} sees own profile (signup trigger row)",
            status == 200 and isinstance(rows, list) and len(rows) == 1,
            f"HTTP {status}",
        )
        status, rows = r.rows(
            me, f"/rest/v1/profiles?id=eq.{other.user_id}&select=id"
        )
        r.record(
            f"user {label} cannot see the other profile",
            status == 200 and _is_empty(rows),
            f"HTTP {status}",
        )
    status, payload = r.call(
        "PATCH",
        f"/rest/v1/profiles?id=eq.{a.user_id}",
        session=b,
        body={"display_name": "rls-probe"},
        prefer="return=representation",
    )
    r.record(
        "user B cannot rename user A's profile",
        status == 200 and _is_empty(payload),
        f"HTTP {status}",
    )

    # --- A writes sentinel sync rows --------------------------------
    status, payload = r.call(
        "POST",
        "/rest/v1/ayah_marks",
        session=a,
        body={"owner_id": a.user_id, **MARK_A},
        prefer="resolution=merge-duplicates,return=representation",
    )
    if r.record(
        "user A upserts own ayah mark",
        status in (200, 201) and isinstance(payload, list) and len(payload) == 1,
        f"HTTP {status}",
    ):
        r.cleanup.append(("mark_a", a))
    status, payload = r.call(
        "POST",
        "/rest/v1/reading_state",
        session=a,
        body={"owner_id": a.user_id, "last_surah": 114, "last_ayah": 6},
        prefer="resolution=merge-duplicates,return=representation",
    )
    if r.record(
        "user A upserts own reading state",
        status in (200, 201) and isinstance(payload, list) and len(payload) == 1,
        f"HTTP {status}",
    ):
        r.cleanup.append(("reading_a", a))
    status, payload = r.call(
        "POST",
        "/rest/v1/sync_tombstones",
        session=a,
        body={
            "owner_id": a.user_id,
            "entity": "ayah_mark",
            "entity_key": TOMBSTONE_KEY,
        },
        prefer="resolution=merge-duplicates,return=representation",
    )
    if r.record(
        "user A upserts own sync tombstone",
        status in (200, 201) and isinstance(payload, list) and len(payload) == 1,
        f"HTTP {status}",
    ):
        r.cleanup.append(("tombstone_a", a))

    # --- B cannot read / modify / delete / forge A's sync rows ------
    for table in ("ayah_marks", "reading_state", "sync_tombstones"):
        status, rows = r.rows(
            b, f"/rest/v1/{table}?owner_id=eq.{a.user_id}&select=owner_id"
        )
        r.record(
            f"user B cannot read user A's {table}",
            status == 200 and _is_empty(rows),
            f"HTTP {status}",
        )
    status, payload = r.call(
        "PATCH",
        f"/rest/v1/ayah_marks?owner_id=eq.{a.user_id}"
        f"&surah=eq.{MARK_A['surah']}&ayah=eq.{MARK_A['ayah']}",
        session=b,
        body={"kind": "memorized"},
        prefer="return=representation",
    )
    r.record(
        "user B update of user A's mark affects zero rows",
        status == 200 and _is_empty(payload),
        f"HTTP {status}",
    )
    status, payload = r.call(
        "DELETE",
        f"/rest/v1/ayah_marks?owner_id=eq.{a.user_id}"
        f"&surah=eq.{MARK_A['surah']}&ayah=eq.{MARK_A['ayah']}",
        session=b,
        prefer="return=representation",
    )
    r.record(
        "user B delete of user A's mark affects zero rows",
        status == 200 and _is_empty(payload),
        f"HTTP {status}",
    )
    status, _ = r.call(
        "POST",
        "/rest/v1/ayah_marks",
        session=b,
        body={"owner_id": a.user_id, "surah": 114, "ayah": 3, "kind": "bookmark"},
        prefer="return=minimal",
    )
    r.record(
        "user B cannot insert a mark owned by user A",
        status in (401, 403),
        f"HTTP {status}",
    )
    status, rows = r.rows(
        a,
        f"/rest/v1/ayah_marks?owner_id=eq.{a.user_id}"
        f"&surah=eq.{MARK_A['surah']}&ayah=eq.{MARK_A['ayah']}&select=kind",
    )
    r.record(
        "user A's mark survived B's probes unchanged",
        status == 200
        and isinstance(rows, list)
        and len(rows) == 1
        and rows[0].get("kind") == MARK_A["kind"],
        f"HTTP {status}",
    )

    # --- anon: no table access at all -------------------------------
    for table in TABLES:
        status, payload = r.call(
            "GET", f"/rest/v1/{table}?select=*&limit=1"
        )
        r.record(
            f"anon has no SELECT on {table}",
            status in (401, 403),
            f"HTTP {status}"
            + (
                " (200 means an anon grant exists; RLS alone is "
                "filtering, which is weaker than the design)"
                if status == 200
                else ""
            ),
        )

    # --- family: outsider sees nothing, invite links by consent -----
    status, payload = r.call(
        "POST",
        "/rest/v1/rpc/create_family",
        session=a,
        body={"p_name": "RLS real-user test family", "p_display_name": "RLS A"},
    )
    family_id = payload if isinstance(payload, str) else None
    if not r.record(
        "user A creates a family via create_family RPC",
        status == 200 and bool(family_id),
        f"HTTP {status}",
    ):
        return
    r.cleanup.append(("family", a, family_id))

    status, payload = r.call(
        "POST",
        "/rest/v1/family_members",
        session=a,
        body={
            "family_id": family_id,
            "profile_id": None,
            "role": "child",
            "display_name": "RLS managed child",
        },
        prefer="return=representation",
    )
    child_id = (
        payload[0].get("id")
        if isinstance(payload, list) and payload and isinstance(payload[0], dict)
        else None
    )
    r.record(
        "guardian A adds a managed child seat",
        status in (200, 201) and bool(child_id),
        f"HTTP {status}",
    )
    if child_id:
        status, _ = r.call(
            "POST",
            "/rest/v1/member_progress",
            session=a,
            body={"member_id": child_id, "memorized_ayahs": 1, "points": 10},
            prefer="return=minimal",
        )
        r.record(
            "guardian A sets managed child progress",
            status in (200, 201),
            f"HTTP {status}",
        )

    invite_code = secrets.token_hex(16)
    status, _ = r.call(
        "POST",
        "/rest/v1/family_invites",
        session=a,
        body={
            "family_id": family_id,
            "code_hash": hashlib.sha256(invite_code.encode()).hexdigest(),
            "role": "child",
            "created_by": a.user_id,
            "expires_at": (
                datetime.now(timezone.utc) + timedelta(days=1)
            ).isoformat(),
        },
        prefer="return=minimal",
    )
    r.record(
        "guardian A creates an invite (hash only)",
        status in (200, 201),
        f"HTTP {status}",
    )

    for table, query in (
        ("families", f"id=eq.{family_id}&select=id"),
        ("family_members", f"family_id=eq.{family_id}&select=id"),
        ("family_invites", f"family_id=eq.{family_id}&select=id"),
    ):
        status, rows = r.rows(b, f"/rest/v1/{table}?{query}")
        r.record(
            f"outsider B cannot see {table} of A's family",
            status == 200 and _is_empty(rows),
            f"HTTP {status}",
        )
    if child_id:
        status, rows = r.rows(
            b, f"/rest/v1/member_progress?member_id=eq.{child_id}&select=member_id"
        )
        r.record(
            "outsider B cannot see managed child progress",
            status == 200 and _is_empty(rows),
            f"HTTP {status}",
        )
    status, payload = r.call(
        "PATCH",
        f"/rest/v1/families?id=eq.{family_id}",
        session=b,
        body={"name": "rls-probe"},
        prefer="return=representation",
    )
    r.record(
        "outsider B cannot rename A's family",
        status == 200 and _is_empty(payload),
        f"HTTP {status}",
    )
    status, _ = r.call(
        "POST",
        "/rest/v1/rpc/accept_family_invite",
        session=b,
        body={"p_code": "wrong-code-wrong-code"},
    )
    r.record(
        "wrong invite code is rejected",
        status >= 400,
        f"HTTP {status}",
    )

    status, payload = r.call(
        "POST",
        "/rest/v1/rpc/accept_family_invite",
        session=b,
        body={"p_code": invite_code, "p_display_name": "RLS B"},
    )
    b_seat = payload if isinstance(payload, str) else None
    if not r.record(
        "user B links by accepting the invite (consent path)",
        status == 200 and bool(b_seat),
        f"HTTP {status}",
    ):
        return
    status, _ = r.call(
        "POST",
        "/rest/v1/rpc/accept_family_invite",
        session=b,
        body={"p_code": invite_code},
    )
    r.record("consumed invite cannot be redeemed twice", status >= 400,
             f"HTTP {status}")

    status, rows = r.rows(
        b, f"/rest/v1/family_members?family_id=eq.{family_id}&select=id,profile_id"
    )
    r.record(
        "linked child B sees only own seat, not siblings",
        status == 200
        and isinstance(rows, list)
        and len(rows) == 1
        and rows[0].get("profile_id") == b.user_id,
        f"HTTP {status}",
    )
    if child_id:
        status, rows = r.rows(
            b,
            f"/rest/v1/member_progress?member_id=eq.{child_id}&select=member_id",
        )
        r.record(
            "linked child B cannot see sibling progress",
            status == 200 and _is_empty(rows),
            f"HTTP {status}",
        )
    status, rows = r.rows(
        b, f"/rest/v1/ayah_marks?owner_id=eq.{a.user_id}&select=owner_id"
    )
    r.record(
        "linked child B cannot see guardian A's private marks",
        status == 200 and _is_empty(rows),
        f"HTTP {status}",
    )

    # B's own mark stays private from guardian A.
    status, _ = r.call(
        "POST",
        "/rest/v1/ayah_marks",
        session=b,
        body={"owner_id": b.user_id, **MARK_B},
        prefer="resolution=merge-duplicates,return=minimal",
    )
    if r.record("user B upserts own ayah mark", status in (200, 201),
                f"HTTP {status}"):
        r.cleanup.append(("mark_b", b))
    status, rows = r.rows(
        a, f"/rest/v1/ayah_marks?owner_id=eq.{b.user_id}&select=owner_id"
    )
    r.record(
        "guardian A cannot see linked child B's private marks",
        status == 200 and _is_empty(rows),
        f"HTTP {status}",
    )

    # Points are guardian-controlled even for the seat owner.
    status, _ = r.call(
        "POST",
        "/rest/v1/member_progress",
        session=b,
        body={"member_id": b_seat, "memorized_ayahs": 2},
        prefer="return=minimal",
    )
    r.record("linked child B reports own progress counts",
             status in (200, 201), f"HTTP {status}")
    status, _ = r.call(
        "PATCH",
        f"/rest/v1/member_progress?member_id=eq.{b_seat}",
        session=b,
        body={"points": 999},
        prefer="return=representation",
    )
    r.record(
        "linked child B cannot inflate own points",
        status >= 400,
        f"HTTP {status}",
    )


def _cleanup(r: Runner, a: Session, b: Session) -> None:
    """Delete sentinel rows/family; residue is reported as a failure."""
    for item in reversed(r.cleanup):
        kind = item[0]
        try:
            if kind == "family":
                _, session, family_id = item
                status, payload = r.call(
                    "DELETE",
                    f"/rest/v1/families?id=eq.{family_id}",
                    session=session,
                    prefer="return=representation",
                )
                ok = status == 200 and isinstance(payload, list) and len(payload) == 1
            elif kind in ("mark_a", "mark_b"):
                session = item[1]
                mark = MARK_A if kind == "mark_a" else MARK_B
                status, payload = r.call(
                    "DELETE",
                    f"/rest/v1/ayah_marks?owner_id=eq.{session.user_id}"
                    f"&surah=eq.{mark['surah']}&ayah=eq.{mark['ayah']}"
                    f"&kind=eq.{mark['kind']}",
                    session=session,
                    prefer="return=representation",
                )
                ok = status == 200 and isinstance(payload, list) and len(payload) == 1
            elif kind == "reading_a":
                session = item[1]
                status, payload = r.call(
                    "DELETE",
                    f"/rest/v1/reading_state?owner_id=eq.{session.user_id}",
                    session=session,
                    prefer="return=representation",
                )
                ok = status == 200 and isinstance(payload, list) and len(payload) == 1
            elif kind == "tombstone_a":
                session = item[1]
                status, payload = r.call(
                    "DELETE",
                    f"/rest/v1/sync_tombstones?owner_id=eq.{session.user_id}"
                    f"&entity_key=eq.{TOMBSTONE_KEY}",
                    session=session,
                    prefer="return=representation",
                )
                ok = status == 200 and isinstance(payload, list) and len(payload) == 1
            else:  # pragma: no cover - defensive
                continue
        except Exception:
            ok = False
        r.record(f"cleanup removes {kind}", ok)


PLAN = """\
Dry run — no network touched. A live run would, in order:
  1. sign in dedicated test users A and B (email/password, anon key);
  2. verify each sees only their own profile;
  3. A writes sentinel ayah mark / reading state / tombstone;
     B must not read, update, delete or forge A's rows;
  4. anon (public key only) must have no SELECT on any of the
     8 tables: {tables};
  5. A creates a throwaway family + managed child + invite;
     outsider B sees none of it, wrong invite code is rejected,
     B links only by accepting the invite, then sees only own
     seat/progress and never A's private marks (and vice versa);
     B cannot inflate own points;
  6. cleanup deletes the family and sentinel rows, then signs
     both users out. Accounts themselves are never created or
     deleted by this script.
To run live: set the ISGHAA_* environment variables documented in
supabase/RLS-REAL-USERS.md, then re-run with --run and
ISGHAA_RLS_CONFIRM={confirm}.""".format(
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
        missing = [
            name
            for name in (
                "ISGHAA_SUPABASE_URL",
                "ISGHAA_SUPABASE_ANON_KEY",
                "ISGHAA_RLS_USER_A_EMAIL",
                "ISGHAA_RLS_USER_A_PASSWORD",
                "ISGHAA_RLS_USER_B_EMAIL",
                "ISGHAA_RLS_USER_B_PASSWORD",
            )
            if not env.get(name, "").strip()
        ]
        if missing:
            out("Not yet configured (names only): " + ", ".join(missing))
        else:
            try:
                config = load_config(env)
                out(f"Configuration shape OK for host {config.host} "
                    "(values not shown).")
            except ConfigError as error:
                out(f"Configuration problem: {error}")
                return 2
        return 0

    if env.get("ISGHAA_RLS_CONFIRM") != CONFIRM_VALUE:
        out(
            "Refusing live run: set ISGHAA_RLS_CONFIRM="
            f"{CONFIRM_VALUE} to confirm dedicated test accounts."
        )
        return 2
    try:
        config = load_config(env)
    except ConfigError as error:
        out(f"Configuration problem: {error}")
        return 2

    out(f"Live RLS real-user test against host {config.host} "
        "(dedicated test accounts only).")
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
