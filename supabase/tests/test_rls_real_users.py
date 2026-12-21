# SPDX-License-Identifier: AGPL-3.0-or-later
"""Fake-transport tests for scripts/rls_real_users.py.

No network, no real users, no real keys: a small stateful fake
implements the Auth/PostgREST semantics the script expects from a
correctly isolated project (signup of generated users, sign-in,
owner/family RLS, delete_my_account), plus deliberately broken
variants (leaky RLS, email confirmation on, transport failure
mid-run) that must make the script fail while still cleaning up.
The live run itself remains unexecuted (see
supabase/RLS-REAL-USERS.md).
"""

import base64
import hashlib
import importlib.util
import json
import pathlib
import sys
import time
import unittest
import urllib.parse

SCRIPT = (
    pathlib.Path(__file__).resolve().parents[1]
    / "scripts"
    / "rls_real_users.py"
)
spec = importlib.util.spec_from_file_location("rls_real_users", SCRIPT)
rls = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = rls  # dataclasses resolve annotations via module
spec.loader.exec_module(rls)

A_ID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
B_ID = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
FAMILY_ID = "ffffffff-ffff-4fff-8fff-ffffffffffff"
CHILD_ID = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
B_SEAT_ID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
INVITE_ID = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"
OWNER_TABLES = (
    "ayah_marks", "reading_state", "sync_tombstones",
    "hifz_plan_state", "stats_daily",
)


def fake_jwt(payload):
    def seg(value):
        raw = json.dumps(value).encode()
        return base64.urlsafe_b64encode(raw).decode().rstrip("=")

    return f"{seg({'alg': 'HS256'})}.{seg(payload)}.fakesignature0123456789"


ENV = {
    "ISGHAA_SUPABASE_URL": "https://example.supabase.co",
    "ISGHAA_SUPABASE_ANON_KEY": fake_jwt({"role": "anon", "ref": "example"}),
    "ISGHAA_RLS_CONFIRM": rls.CONFIRM_VALUE,
}


class FakeSupabase:
    """Minimal correct-RLS simulation with generated-user Auth.

    Variants: leak=True lets B read A's marks; confirm_email=True
    makes signup return no session and sign-in fail (the hosted
    default the runbook warns about); confirm_only_b does that for
    user B only; explode_on=<path substring> raises mid-run.
    """

    def __init__(self, leak=False, confirm_email=False,
                 confirm_only_b=False, explode_on=None):
        self.leak = leak
        self.confirm_email = confirm_email
        self.confirm_only_b = confirm_only_b
        self.explode_on = explode_on
        self.calls = []       # (method, path)
        self.headers = []     # header dicts, for key assertions
        self.users = {}       # email -> {id, password, confirmed, alive}
        self.tokens = {}      # token -> user id
        self.owner_rows = {t: {} for t in OWNER_TABLES}  # key -> row
        self.family = None
        self.members = {}
        self.progress = {}
        self.consents = set()
        self.invite_hash = None
        self.invite_used = False
        self.b_linked = False
        self._token_seq = 0

    # -- helpers ----------------------------------------------------
    def _new_token(self, user_id):
        self._token_seq += 1
        token = f"token-{user_id[0]}-{self._token_seq}"
        self.tokens[token] = user_id
        return token

    def _alive(self, user_id):
        return any(
            u["id"] == user_id and u["alive"] for u in self.users.values()
        )

    def __call__(self, method, url, headers, body):
        parsed = urllib.parse.urlparse(url)
        path, query = parsed.path, urllib.parse.parse_qs(parsed.query)
        self.calls.append((method, path))
        self.headers.append(headers)
        if self.explode_on and self.explode_on in path:
            raise ConnectionError("fake transport explosion")
        token = headers["Authorization"].removeprefix("Bearer ")
        me = self.tokens.get(token)
        if me is not None and not self._alive(me):
            me = None  # deleted account: old JWT reads nothing

        if path == "/auth/v1/signup":
            return self._signup(body or {})
        if path == "/auth/v1/token":
            return self._sign_in(body or {})
        if path == "/auth/v1/logout":
            self.tokens.pop(token, None)
            return 204, None
        if me is None:  # anon, or a dead account's JWT on profiles
            if path == "/rest/v1/profiles" and method == "GET" \
                    and token in self.tokens:
                return 200, []
            return 401, {"message": "permission denied"}

        table = path.removeprefix("/rest/v1/")
        eq = {k: v[0].removeprefix("eq.") for k, v in query.items()}

        if table == "rpc/delete_my_account":
            for user in self.users.values():
                if user["id"] == me:
                    user["alive"] = False
            if me == A_ID:
                self.family = None
                self.members = {}
                self.progress = {}
                self.consents = set()
            for store in self.owner_rows.values():
                for key in [k for k in store if k[0] == me]:
                    del store[key]
            return 204, None
        if table == "profiles":
            if method == "GET":
                wanted = eq.get("id")
                return 200, [{"id": me}] if wanted == me else []
            if method == "PATCH":
                return 200, [{"id": me}] if eq.get("id") == me else []
            return 403, {"message": "permission denied"}  # no DELETE/forge
        if table in OWNER_TABLES:
            return self._owner_table(table, method, me, eq, body)
        if table == "families":
            if method == "POST":
                return 403, {"message": "permission denied"}  # RPC only
            if method == "GET":
                visible = me == A_ID or self.b_linked
                return 200, [{"id": FAMILY_ID}] if visible and self.family else []
            if method in ("PATCH", "DELETE"):
                if me != A_ID or not self.family:
                    return 200, []
                if method == "DELETE":
                    self.family = None
                    self.members = {}
                    self.progress = {}
                    self.consents = set()
                return 200, [{"id": FAMILY_ID}]
        if table == "rpc/create_family":
            self.family = FAMILY_ID
            self.members["seat-a"] = {
                "id": "seat-a", "family_id": FAMILY_ID,
                "profile_id": A_ID, "role": "guardian",
            }
            return 200, FAMILY_ID
        if table == "family_members":
            if method == "POST":
                if me != A_ID or body.get("profile_id") is not None:
                    return 403, {"message": "rls"}
                self.members[CHILD_ID] = {"id": CHILD_ID, **body}
                return 201, [{"id": CHILD_ID}]
            if method == "GET":
                if me == A_ID:
                    return 200, list(self.members.values())
                if self.b_linked:
                    return 200, [self.members[B_SEAT_ID]]
                return 200, []
            if method in ("PATCH", "DELETE"):
                if me != A_ID:
                    return 200, []
                return 200, [{"id": eq.get("id")}]
        if table == "rpc/grant_progress_consent":
            member = (body or {}).get("p_member_id")
            allowed = (member == CHILD_ID and me == A_ID) or (
                member == B_SEAT_ID and me == B_ID
            )
            if not allowed:
                return 403, {"message": "consent grantor"}
            self.consents.add(member)
            return 204, None
        if table == "family_progress_consents":
            if method == "GET":
                member = eq.get("member_id")
                visible = me == A_ID or member == B_SEAT_ID
                if visible and member in self.consents:
                    return 200, [{"member_id": member}]
                return 200, []
            return 403, {"message": "rpc only"}
        if table == "member_progress":
            return self._progress(method, me, eq, body)
        if table == "family_invites":
            if method == "POST":
                if me != A_ID or body.get("created_by") != me:
                    return 403, {"message": "rls"}
                self.invite_hash = body["code_hash"]
                return 201, [{"id": INVITE_ID}]
            if method == "GET":
                return 200, [{"id": INVITE_ID}] if me == A_ID else []
            if method in ("PATCH", "DELETE"):
                return 200, [{"id": INVITE_ID}] if me == A_ID else []
        if table == "rpc/accept_family_invite":
            code = (body or {}).get("p_code", "")
            digest = hashlib.sha256(code.encode()).hexdigest()
            if digest != self.invite_hash or self.invite_used:
                return 400, {"message": "invalid invite"}
            self.invite_used = True
            self.b_linked = True
            self.members[B_SEAT_ID] = {
                "id": B_SEAT_ID, "family_id": FAMILY_ID,
                "profile_id": B_ID, "role": "child",
            }
            return 200, B_SEAT_ID
        return 404, {"message": f"unhandled {method} {path}"}

    def _signup(self, body):
        email = body.get("email", "")
        label = "-b-" if "-b-" in email else "-a-"
        user_id = B_ID if label == "-b-" else A_ID
        confirm = self.confirm_email or (
            self.confirm_only_b and user_id == B_ID
        )
        self.users[email] = {
            "id": user_id, "password": body.get("password"),
            "confirmed": not confirm, "alive": True,
        }
        if confirm:
            # Hosted default: user object, no session.
            return 200, {"id": user_id, "identities": [{}]}
        return 200, {
            "access_token": self._new_token(user_id),
            "user": {"id": user_id},
        }

    def _sign_in(self, body):
        user = self.users.get(body.get("email", ""))
        if (
            user is None or not user["alive"] or not user["confirmed"]
            or user["password"] != body.get("password")
        ):
            return 400, {"error": "invalid_grant"}
        return 200, {
            "access_token": self._new_token(user["id"]),
            "user": {"id": user["id"]},
        }

    def _owner_key(self, table, row):
        if table == "ayah_marks":
            return (row["owner_id"], row["surah"], row["ayah"], row["kind"])
        if table == "sync_tombstones":
            return (row["owner_id"], row["entity_key"])
        if table == "stats_daily":
            return (row["owner_id"], row["day"], row["kind"])
        return (row["owner_id"],)

    def _matches(self, table, key, eq):
        if key[0] != eq.get("owner_id"):
            return False
        if table == "ayah_marks":
            return (
                ("surah" not in eq or str(key[1]) == eq["surah"])
                and ("ayah" not in eq or str(key[2]) == eq["ayah"])
                and ("kind" not in eq or key[3] == eq["kind"])
            )
        if table == "sync_tombstones":
            return "entity_key" not in eq or key[1] == eq["entity_key"]
        if table == "stats_daily":
            return (
                ("day" not in eq or key[1] == eq["day"])
                and ("kind" not in eq or key[2] == eq["kind"])
            )
        return True

    def _owner_table(self, table, method, me, eq, body):
        store = self.owner_rows[table]
        if method == "POST":
            if body["owner_id"] != me:
                return 403, {"message": "rls"}
            store[self._owner_key(table, body)] = dict(body)
            return 201, [dict(body)]
        if method == "GET":
            if self.leak and table == "ayah_marks" and me == B_ID \
                    and eq.get("owner_id") == A_ID:
                return 200, [{"owner_id": A_ID}]  # isolation breach
            if eq.get("owner_id") != me:
                return 200, []
            return 200, [
                dict(row) for key, row in store.items()
                if self._matches(table, key, eq)
            ]
        if method in ("PATCH", "DELETE"):
            if eq.get("owner_id") != me:
                return 200, []
            keys = [k for k in store if self._matches(table, k, eq)]
            if not keys:
                return 200, []
            rows = []
            for key in keys:
                if method == "DELETE":
                    rows.append(store.pop(key))
                else:
                    store[key].update(body or {})
                    rows.append(dict(store[key]))
            return 200, rows
        return 404, None

    def _progress(self, method, me, eq, body):
        if method == "POST":
            member = body["member_id"]
            if member not in self.consents:
                return 403, {"message": "consent required"}
            if member == CHILD_ID and me != A_ID:
                return 403, {"message": "rls"}
            if member == B_SEAT_ID and me == B_ID and (
                body.get("points") or body.get("wird_target_ayahs")
            ):
                return 403, {"message": "guardian-controlled"}
            self.progress[member] = dict(body)
            return 201, [dict(body)]
        if method == "GET":
            member = eq.get("member_id")
            visible = me == A_ID or member == B_SEAT_ID
            if visible and member in self.progress:
                return 200, [self.progress[member]]
            return 200, []
        if method == "PATCH":
            member = eq.get("member_id")
            if member == B_SEAT_ID and me == B_ID:
                if "points" in (body or {}) \
                        or "wird_target_ayahs" in (body or {}):
                    return 403, {"message": "guardian-controlled"}
                return 200, [{"member_id": member}]
            if me == A_ID and member in self.progress:
                return 200, [{"member_id": member}]
            return 200, []
        if method == "DELETE":
            member = eq.get("member_id")
            if me == A_ID and member in self.progress:
                del self.progress[member]
                return 200, [{"member_id": member}]
            return 200, []
        return 404, None


class ConfigAndGatesTest(unittest.TestCase):
    def test_dry_run_touches_no_network(self):
        fake = FakeSupabase()
        lines = []
        code = rls.main([], env=dict(ENV), transport=fake, out=lines.append)
        self.assertEqual(code, 0)
        self.assertEqual(fake.calls, [])
        self.assertIn("Dry run", "\n".join(lines))
        self.assertNotIn(ENV["ISGHAA_SUPABASE_ANON_KEY"], "\n".join(lines))

    def test_dry_run_without_config_refuses_clearly(self):
        fake = FakeSupabase()
        lines = []
        code = rls.main([], env={}, transport=fake, out=lines.append)
        self.assertEqual(code, 2)
        self.assertEqual(fake.calls, [])
        output = "\n".join(lines)
        self.assertIn("ISGHAA_SUPABASE_URL", output)
        self.assertIn("ISGHAA_SUPABASE_ANON_KEY", output)

    def test_live_run_without_confirm_is_refused(self):
        fake = FakeSupabase()
        env = dict(ENV)
        del env["ISGHAA_RLS_CONFIRM"]
        code = rls.main(["--run"], env=env, transport=fake,
                        out=lambda _: None)
        self.assertEqual(code, 2)
        self.assertEqual(fake.calls, [])

    def test_live_run_without_config_is_refused(self):
        fake = FakeSupabase()
        lines = []
        code = rls.main(
            ["--run"], env={"ISGHAA_RLS_CONFIRM": rls.CONFIRM_VALUE},
            transport=fake, out=lines.append,
        )
        self.assertEqual(code, 2)
        self.assertEqual(fake.calls, [])
        self.assertIn("missing environment variables", "\n".join(lines))

    def test_privileged_and_opaque_keys_rejected_before_network(self):
        for key in (
            fake_jwt({"role": "service_role", "ref": "example"}),
            "sb_secret_faketestvalue0123456789abcdef",
            fake_jwt({"role": "anon", "ref": "otherproject"}),
            fake_jwt({"role": "anon", "ref": "example",
                      "exp": int(time.time()) - 60}),
            "opaque-key-that-might-be-secret-0123456789",
            "aaaaaaaaaa.bbbbbbbbbb.cccccccccc",
        ):
            env = dict(ENV, ISGHAA_SUPABASE_ANON_KEY=key)
            with self.assertRaises(rls.ConfigError, msg=key[:20]):
                rls.load_config(env)

    def test_publishable_key_and_local_http_accepted(self):
        env = dict(
            ENV,
            ISGHAA_SUPABASE_URL="http://localhost:54321",
            ISGHAA_SUPABASE_ANON_KEY="sb_publishable_faketestvalue0123456789",
        )
        self.assertEqual(rls.load_config(env).host, "localhost")

    def test_public_http_and_bad_email_domain_rejected(self):
        with self.assertRaises(rls.ConfigError):
            rls.load_config(
                dict(ENV, ISGHAA_SUPABASE_URL="http://example.supabase.co")
            )
        for domain in ("https://example.com", "user@example.com",
                       "example", "exa mple.com"):
            with self.assertRaises(rls.ConfigError, msg=domain):
                rls.load_config(dict(ENV, ISGHAA_RLS_EMAIL_DOMAIN=domain))
        config = rls.load_config(
            dict(ENV, ISGHAA_RLS_EMAIL_DOMAIN="RLS.Test.Example.org")
        )
        self.assertEqual(config.email_domain, "rls.test.example.org")

    def test_generated_credentials_are_unique_and_strong(self):
        a = rls.generate_credentials("A", "abc123", "example.com")
        b = rls.generate_credentials("B", "abc123", "example.com")
        self.assertNotEqual(a.email, b.email)
        self.assertNotEqual(a.password, b.password)
        self.assertIn("abc123", a.email)
        self.assertGreaterEqual(len(a.password), 32)
        for cls in (str.islower, str.isupper, str.isdigit):
            self.assertTrue(any(cls(c) for c in a.password))
        self.assertNotIn(a.password, repr(a))


class FakeLiveRunTest(unittest.TestCase):
    def run_live(self, fake, env=None):
        lines = []
        code = rls.main(["--run"], env=dict(env or ENV), transport=fake,
                        out=lines.append)
        return code, "\n".join(lines)

    def test_correct_isolation_passes_and_cleans_up_everything(self):
        fake = FakeSupabase()
        code, output = self.run_live(fake)
        self.assertEqual(code, 0, output)
        self.assertNotIn("FAIL", output)
        # Two generated users were created via Auth signup...
        signups = [c for c in fake.calls if c[1] == "/auth/v1/signup"]
        self.assertEqual(len(signups), 2)
        # ...and everything they wrote, plus the accounts, is gone.
        for table, store in fake.owner_rows.items():
            self.assertEqual(store, {}, table)
        self.assertIsNone(fake.family)
        self.assertEqual(fake.members, {})
        self.assertEqual(fake.progress, {})
        self.assertTrue(fake.users)
        self.assertTrue(all(not u["alive"] for u in fake.users.values()))
        # All 11 tables were anon-probed.
        for table in rls.TABLES:
            self.assertIn(f"anon has no SELECT on {table}", output)
        self.assertEqual(len(rls.TABLES), 11)

    def test_only_public_key_and_user_tokens_are_sent(self):
        fake = FakeSupabase()
        code, output = self.run_live(fake)
        self.assertEqual(code, 0, output)
        for headers in fake.headers:
            self.assertEqual(
                headers["apikey"], ENV["ISGHAA_SUPABASE_ANON_KEY"]
            )
            bearer = headers["Authorization"].removeprefix("Bearer ")
            self.assertTrue(
                bearer == ENV["ISGHAA_SUPABASE_ANON_KEY"]
                or bearer.startswith("token-"),
                bearer,
            )

    def test_leaky_isolation_fails_loudly_but_still_cleans_up(self):
        fake = FakeSupabase(leak=True)
        code, output = self.run_live(fake)
        self.assertEqual(code, 1)
        self.assertIn("FAIL", output)
        self.assertTrue(all(not u["alive"] for u in fake.users.values()))
        self.assertIsNone(fake.family)

    def test_email_confirmation_on_fails_with_diagnosis(self):
        fake = FakeSupabase(confirm_email=True)
        code, output = self.run_live(fake)
        self.assertEqual(code, 1)
        self.assertIn("Confirm email", output)
        self.assertIn("run id", output)
        # No session exists, so no account deletion could be faked.
        self.assertNotIn(
            ("POST", "/rest/v1/rpc/delete_my_account"), fake.calls
        )

    def test_second_user_blocked_still_deletes_first_account(self):
        fake = FakeSupabase(confirm_only_b=True)
        code, output = self.run_live(fake)
        self.assertEqual(code, 1, output)
        alive = [u for u in fake.users.values() if u["alive"]]
        # Only the unconfirmed B remains (manual dashboard removal);
        # A was deleted by cleanup.
        self.assertEqual(len(alive), 1)
        self.assertEqual(alive[0]["id"], B_ID)
        self.assertIn("cleanup deletes generated account A", output)

    def test_transport_failure_mid_run_still_cleans_up(self):
        fake = FakeSupabase(explode_on="rpc/create_family")
        code, output = self.run_live(fake)
        self.assertEqual(code, 1, output)
        self.assertIn("FAIL", output)
        self.assertTrue(all(not u["alive"] for u in fake.users.values()))
        for store in fake.owner_rows.values():
            self.assertEqual(store, {})

    def test_output_never_contains_secrets_or_emails(self):
        fake = FakeSupabase()
        code, output = self.run_live(fake)
        self.assertEqual(code, 0, output)
        secrets_to_hide = [ENV["ISGHAA_SUPABASE_ANON_KEY"]]
        secrets_to_hide += list(fake.users)  # generated emails
        secrets_to_hide += [u["password"] for u in fake.users.values()]
        secrets_to_hide += list(fake.tokens)
        for secret in secrets_to_hide:
            self.assertNotIn(secret, output)


if __name__ == "__main__":
    unittest.main()
