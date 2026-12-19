# SPDX-License-Identifier: AGPL-3.0-or-later
"""Fake-transport tests for scripts/rls_real_users.py.

No network, no real users, no real keys: a small stateful fake
implements the Auth/PostgREST semantics the script expects from a
correctly isolated project, plus a deliberately leaky variant that
must make the script fail. The live run itself remains unexecuted
(see supabase/RLS-REAL-USERS.md).
"""

import base64
import hashlib
import importlib.util
import json
import pathlib
import sys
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


def fake_jwt(payload):
    def seg(value):
        raw = json.dumps(value).encode()
        return base64.urlsafe_b64encode(raw).decode().rstrip("=")

    return f"{seg({'alg': 'HS256'})}.{seg(payload)}.fakesignature0123456789"


ENV = {
    "ISGHAA_SUPABASE_URL": "https://example.supabase.co",
    "ISGHAA_SUPABASE_ANON_KEY": fake_jwt({"role": "anon", "ref": "example"}),
    "ISGHAA_RLS_USER_A_EMAIL": "rls-a@example.invalid",
    "ISGHAA_RLS_USER_A_PASSWORD": "fake-password-a",
    "ISGHAA_RLS_USER_B_EMAIL": "rls-b@example.invalid",
    "ISGHAA_RLS_USER_B_PASSWORD": "fake-password-b",
    "ISGHAA_RLS_CONFIRM": rls.CONFIRM_VALUE,
}


class FakeSupabase:
    """Minimal correct-RLS simulation; leak=True breaks one check."""

    def __init__(self, leak=False):
        self.leak = leak
        self.calls = []
        self.marks = {}  # (owner, surah, ayah, kind) -> row
        self.reading = {}
        self.tombstones = {}
        self.family = None
        self.members = {}  # id -> row
        self.progress = {}
        self.invite_hash = None
        self.invite_used = False
        self.b_linked = False

    def __call__(self, method, url, headers, body):
        self.calls.append((method, url))
        parsed = urllib.parse.urlparse(url)
        path, query = parsed.path, urllib.parse.parse_qs(parsed.query)
        token = headers["Authorization"].removeprefix("Bearer ")
        me = {"token-a": A_ID, "token-b": B_ID}.get(token)

        if path == "/auth/v1/token":
            email = (body or {}).get("email")
            if email == ENV["ISGHAA_RLS_USER_A_EMAIL"]:
                return 200, {"access_token": "token-a", "user": {"id": A_ID}}
            if email == ENV["ISGHAA_RLS_USER_B_EMAIL"]:
                return 200, {"access_token": "token-b", "user": {"id": B_ID}}
            return 400, {"error": "invalid"}
        if path == "/auth/v1/logout":
            return 204, None
        if me is None:  # anon: no grants at all
            return 401, {"message": "permission denied"}

        table = path.removeprefix("/rest/v1/")
        eq = {k: v[0].removeprefix("eq.") for k, v in query.items()}

        if table == "profiles":
            if method == "GET":
                wanted = eq.get("id")
                return 200, [{"id": me}] if wanted == me else []
            return 200, []  # PATCH of other profile: zero rows
        if table == "ayah_marks":
            return self._marks(method, me, eq, body)
        if table in ("reading_state", "sync_tombstones"):
            store = self.reading if table == "reading_state" else self.tombstones
            if method == "POST":
                store[me] = body
                return 201, [body]
            if method == "GET":
                owner = eq.get("owner_id")
                return 200, [store[owner]] if owner == me and me in store else []
            if method == "DELETE":
                return 200, [store.pop(me)] if me in store else []
        if table == "rpc/create_family":
            self.family = FAMILY_ID
            self.members["seat-a"] = {
                "id": "seat-a", "family_id": FAMILY_ID,
                "profile_id": A_ID, "role": "guardian",
            }
            return 200, FAMILY_ID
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
        if table == "families":
            if method == "GET":
                visible = me == A_ID or self.b_linked
                return 200, [{"id": FAMILY_ID}] if visible and self.family else []
            if method == "PATCH":
                return 200, [{"id": FAMILY_ID}] if me == A_ID else []
            if method == "DELETE":
                if me == A_ID and self.family:
                    self.family = None
                    return 200, [{"id": FAMILY_ID}]
                return 200, []
        if table == "family_members":
            if method == "POST":
                self.members[CHILD_ID] = {"id": CHILD_ID, **body}
                return 201, [{"id": CHILD_ID}]
            if method == "GET":
                if me == A_ID:
                    return 200, list(self.members.values())
                if self.b_linked:
                    return 200, [self.members[B_SEAT_ID]]
                return 200, []
        if table == "member_progress":
            if method == "POST":
                self.progress[body["member_id"]] = body
                return 201, [body]
            if method == "GET":
                member = eq.get("member_id")
                if me == A_ID and member in self.progress:
                    return 200, [self.progress[member]]
                return 200, []
            if method == "PATCH":
                if "points" in (body or {}) and me == B_ID:
                    return 403, {"message": "points are guardian-controlled"}
                return 200, []
        if table == "family_invites":
            if method == "POST":
                self.invite_hash = body["code_hash"]
                return 201, [body]
            if method == "GET":
                return 200, [{"id": "inv"}] if me == A_ID else []
        return 404, {"message": f"unhandled {method} {path}"}

    def _marks(self, method, me, eq, body):
        if method == "POST":
            if body["owner_id"] != me:
                return 403, {"message": "rls"}
            key = (me, body["surah"], body["ayah"], body["kind"])
            self.marks[key] = body
            return 201, [body]
        if method == "GET":
            owner = eq.get("owner_id")
            if self.leak and me == B_ID and owner == A_ID:
                return 200, [{"owner_id": A_ID}]  # isolation breach
            if owner != me:
                return 200, []
            rows = [row for (o, *_), row in self.marks.items() if o == me]
            if "surah" in eq:
                rows = [r for r in rows if str(r["surah"]) == eq["surah"]]
            return 200, rows
        if method in ("PATCH", "DELETE"):
            owner = eq.get("owner_id")
            if owner != me:
                return 200, []
            key = next(
                (k for k in self.marks
                 if k[0] == me and str(k[1]) == eq.get("surah")
                 and str(k[2]) == eq.get("ayah")
                 and ("kind" not in eq or k[3] == eq["kind"])),
                None,
            )
            if key is None:
                return 200, []
            row = self.marks.pop(key) if method == "DELETE" else self.marks[key]
            return 200, [row]
        return 404, None


class DryRunAndGatesTest(unittest.TestCase):
    def test_dry_run_touches_no_network(self):
        fake = FakeSupabase()
        lines = []
        code = rls.main([], env=dict(ENV), transport=fake, out=lines.append)
        self.assertEqual(code, 0)
        self.assertEqual(fake.calls, [])
        self.assertIn("Dry run", "\n".join(lines))

    def test_live_run_without_confirm_is_refused(self):
        fake = FakeSupabase()
        env = dict(ENV)
        del env["ISGHAA_RLS_CONFIRM"]
        code = rls.main(["--run"], env=env, transport=fake, out=lambda _: None)
        self.assertEqual(code, 2)
        self.assertEqual(fake.calls, [])

    def test_privileged_keys_rejected_before_network(self):
        for key in (
            fake_jwt({"role": "service_role", "ref": "example"}),
            "sb_secret_faketestvalue0123456789abcdef",
            fake_jwt({"role": "anon", "ref": "otherproject"}),
            "aaaaaaaaaa.bbbbbbbbbb.cccccccccc",
        ):
            env = dict(ENV, ISGHAA_SUPABASE_ANON_KEY=key)
            with self.assertRaises(rls.ConfigError):
                rls.load_config(env)

    def test_publishable_key_and_local_http_accepted(self):
        env = dict(
            ENV,
            ISGHAA_SUPABASE_URL="http://localhost:54321",
            ISGHAA_SUPABASE_ANON_KEY="sb_publishable_faketestvalue0123456789",
        )
        self.assertEqual(rls.load_config(env).host, "localhost")

    def test_same_account_and_public_http_rejected(self):
        with self.assertRaises(rls.ConfigError):
            rls.load_config(
                dict(ENV, ISGHAA_RLS_USER_B_EMAIL=ENV["ISGHAA_RLS_USER_A_EMAIL"])
            )
        with self.assertRaises(rls.ConfigError):
            rls.load_config(
                dict(ENV, ISGHAA_SUPABASE_URL="http://example.supabase.co")
            )


class FakeLiveRunTest(unittest.TestCase):
    def test_correct_isolation_passes_and_cleans_up(self):
        fake = FakeSupabase()
        lines = []
        code = rls.main(["--run"], env=dict(ENV), transport=fake,
                        out=lines.append)
        output = "\n".join(lines)
        self.assertEqual(code, 0, output)
        self.assertNotIn("FAIL", output)
        # Cleanup really removed the sentinel data from the fake.
        self.assertEqual(fake.marks, {})
        self.assertEqual(fake.reading, {})
        self.assertEqual(fake.tombstones, {})
        self.assertIsNone(fake.family)

    def test_leaky_isolation_fails_loudly(self):
        fake = FakeSupabase(leak=True)
        lines = []
        code = rls.main(["--run"], env=dict(ENV), transport=fake,
                        out=lines.append)
        self.assertEqual(code, 1)
        self.assertIn("FAIL", "\n".join(lines))

    def test_output_never_contains_secrets_or_emails(self):
        fake = FakeSupabase()
        lines = []
        rls.main(["--run"], env=dict(ENV), transport=fake, out=lines.append)
        output = "\n".join(lines)
        for secret in (
            ENV["ISGHAA_SUPABASE_ANON_KEY"],
            ENV["ISGHAA_RLS_USER_A_PASSWORD"],
            ENV["ISGHAA_RLS_USER_B_PASSWORD"],
            ENV["ISGHAA_RLS_USER_A_EMAIL"],
            ENV["ISGHAA_RLS_USER_B_EMAIL"],
            "token-a",
            "token-b",
        ):
            self.assertNotIn(secret, output)


if __name__ == "__main__":
    unittest.main()
