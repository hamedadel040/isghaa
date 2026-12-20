"""Static verification of the Isghaa Supabase schema — no live server.

These tests parse the migration SQL and assert the security contract:
RLS on every table, exact policy/grant matrix, no anon access, no
permissive policies, cascade deletion, CHECK ranges mirroring the
Flutter validators, hardened definer functions, and no secrets.

They do NOT prove the SQL runs on Postgres or that RLS behaves as
intended against a real project; that still needs a staging apply
with two test users (see supabase/README.md). Run with either:

    python3 -m unittest discover -s supabase/tests -v
    python3 -m pytest supabase/tests -q
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SUPABASE = ROOT / "supabase"
MIGRATIONS = sorted((SUPABASE / "migrations").glob("*.sql"))


def strip_comments(sql: str) -> str:
    return re.sub(r"--[^\n]*", "", sql)


SQL = "\n".join(
    strip_comments(p.read_text(encoding="utf-8")) for p in MIGRATIONS
)
SQL_LOWER = SQL.lower()

EXPECTED_TABLES = {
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
}

# Exact policy matrix: table -> set of commands with a policy.
# Deliberate absences: no families INSERT (create_family RPC only),
# no profiles DELETE (delete_my_account RPC only).
EXPECTED_POLICIES = {
    "profiles": {"select", "insert", "update"},
    "families": {"select", "update", "delete"},
    "family_members": {"select", "insert", "update", "delete"},
    "member_progress": {"select", "insert", "update", "delete"},
    "ayah_marks": {"all"},
    "reading_state": {"all"},
    "sync_tombstones": {"all"},
    "family_invites": {"select", "insert", "update", "delete"},
    "hifz_plan_state": {"all"},
    "stats_daily": {"all"},
    # Consent rows are read-only via the API; writes are RPC-only.
    "family_progress_consents": {"select"},
}

# Exact table grants to authenticated (RLS is the second gate).
EXPECTED_GRANTS = {
    "profiles": {"select", "insert", "update"},
    "families": {"select", "update", "delete"},
    "family_members": {"select", "insert", "update", "delete"},
    "member_progress": {"select", "insert", "update", "delete"},
    "ayah_marks": {"select", "insert", "update", "delete"},
    "reading_state": {"select", "insert", "update", "delete"},
    "sync_tombstones": {"select", "insert", "update", "delete"},
    "family_invites": {"select", "insert", "update", "delete"},
    "hifz_plan_state": {"select", "insert", "update", "delete"},
    "stats_daily": {"select", "insert", "update", "delete"},
    "family_progress_consents": {"select"},
}


def parse_policies():
    pattern = re.compile(
        r"create\s+policy\s+(\w+)\s+on\s+public\.(\w+)\s+"
        r"for\s+(\w+)\s+to\s+([\w,\s]+?)\s*(using|with\s+check)\b(.*?);",
        re.IGNORECASE | re.DOTALL,
    )
    return [
        {
            "name": m.group(1),
            "table": m.group(2),
            "command": m.group(3).lower(),
            "roles": {r.strip() for r in m.group(4).split(",")},
            "body": m.group(5) + m.group(6),
        }
        for m in pattern.finditer(SQL)
    ]


class MigrationShapeTest(unittest.TestCase):
    def test_migrations_exist_and_are_ordered(self):
        self.assertGreaterEqual(len(MIGRATIONS), 3)
        names = [p.name for p in MIGRATIONS]
        for name in names:
            self.assertRegex(name, r"^\d{14}_[a-z0-9_]+\.sql$")
        stamps = [n[:14] for n in names]
        self.assertEqual(stamps, sorted(stamps))
        self.assertEqual(len(set(stamps)), len(stamps))

    def test_expected_tables_created(self):
        created = set(
            re.findall(r"create\s+table\s+public\.(\w+)", SQL_LOWER)
        )
        self.assertEqual(created, EXPECTED_TABLES)

    def test_no_destructive_or_secret_statements(self):
        for banned in (
            "drop table",
            "drop schema",
            "truncate",
            "alter table public.profiles disable",
            "disable row level security",
        ):
            self.assertNotIn(banned, SQL_LOWER)
        # Secret shapes must never appear in migrations.
        self.assertIsNone(re.search(r"sbp_[a-z0-9]{10,}", SQL_LOWER))
        self.assertIsNone(re.search(r"eyj[a-z0-9_-]{20,}", SQL_LOWER))
        self.assertIsNone(
            re.search(r"postgres(ql)?://[^/\s]+:[^@\s]+@", SQL_LOWER)
        )


class RlsContractTest(unittest.TestCase):
    def test_rls_enabled_on_every_table(self):
        enabled = set(
            re.findall(
                r"alter\s+table\s+public\.(\w+)\s+"
                r"enable\s+row\s+level\s+security",
                SQL_LOWER,
            )
        )
        self.assertEqual(enabled, EXPECTED_TABLES)

    def test_policy_matrix_exact(self):
        matrix = {}
        for policy in parse_policies():
            matrix.setdefault(policy["table"], set()).add(
                policy["command"]
            )
        self.assertEqual(matrix, EXPECTED_POLICIES)

    def test_no_anon_or_public_policies(self):
        for policy in parse_policies():
            self.assertEqual(
                policy["roles"],
                {"authenticated"},
                f"policy {policy['name']} roles {policy['roles']}",
            )

    def test_no_permissive_policy_bodies(self):
        for policy in parse_policies():
            body = policy["body"].lower()
            self.assertIsNone(
                re.search(r"(using|with\s+check)\s*\(\s*true\s*\)", body),
                policy["name"],
            )
            # Every policy must scope to the caller, directly or via a
            # private helper that itself keys off auth.uid().
            self.assertTrue(
                "auth.uid()" in body
                or "private.is_family_guardian" in body
                or "private.is_family_member" in body
                or "private.can_view_member" in body,
                policy["name"],
            )

    def test_grant_matrix_exact_and_no_anon_grants(self):
        grants = {}
        for m in re.finditer(
            r"grant\s+([\w,\s]+?)\s+on\s+public\.(\w+)\s+to\s+(\w+)\s*;",
            SQL_LOWER,
        ):
            privileges = {p.strip() for p in m.group(1).split(",")}
            table, role = m.group(2), m.group(3)
            self.assertEqual(role, "authenticated", m.group(0))
            grants.setdefault(table, set()).update(privileges)
        self.assertEqual(grants, EXPECTED_GRANTS)

    def test_anon_revoked_everywhere(self):
        for table in EXPECTED_TABLES:
            self.assertRegex(
                SQL_LOWER,
                rf"revoke\s+all\s+on\s+public\.{table}\s+"
                rf"from\s+public,\s*anon,\s*authenticated",
            )
        self.assertIn(
            "revoke all on schema private from anon", SQL_LOWER
        )

    def test_guardian_managed_insert_requires_null_profile(self):
        # Consent: a guardian cannot attach someone else's account;
        # linking happens only by redeeming an invite.
        insert_policy = next(
            p
            for p in parse_policies()
            if p["name"] == "family_members_insert_guardian"
        )
        body = insert_policy["body"].lower()
        self.assertIn("profile_id is null", body)
        self.assertIn("role = 'child'", body)

    def test_invite_insert_attributable_to_caller(self):
        policy = next(
            p
            for p in parse_policies()
            if p["name"] == "family_invites_insert_guardian"
        )
        self.assertIn("created_by = (select auth.uid())",
                      policy["body"].lower())


class DeletionCascadeTest(unittest.TestCase):
    def test_every_fk_cascades_except_two_documented_set_nulls(self):
        references = re.findall(
            r"references\s+(?:public|auth)\.(\w+)\s*\(id\)\s+"
            r"on\s+delete\s+(cascade|set\s+null)",
            SQL_LOWER,
        )
        all_refs = re.findall(
            r"references\s+(?:public|auth)\.\w+\s*\(id\)", SQL_LOWER
        )
        # No FK may omit its ON DELETE action.
        self.assertEqual(len(references), len(all_refs))
        set_nulls = [r for r in references if r[1] != "cascade"]
        # families.created_by + member_progress.updated_by only:
        # deleting one guardian must not destroy the shared family or
        # the child's progress, but the identity link is erased.
        self.assertEqual(len(set_nulls), 2)
        self.assertEqual(
            {target for target, _ in set_nulls}, {"profiles"}
        )

    def test_delete_my_account_removes_auth_user(self):
        self.assertRegex(
            SQL_LOWER, r"delete\s+from\s+auth\.users\s+u\s+where\s+"
            r"u\.id\s*=\s*v_uid"
        )

    def test_last_guardian_logic_present(self):
        # Direct removal blocked while profile exists; account-deletion
        # cascade removes the orphaned family instead.
        self.assertIn("cannot remove the last guardian", SQL_LOWER)
        self.assertIn("cannot demote the last guardian", SQL_LOWER)
        self.assertRegex(
            SQL_LOWER,
            r"delete\s+from\s+public\.families\s+f\s+where\s+"
            r"f\.id\s*=\s*old\.family_id",
        )


class FunctionHardeningTest(unittest.TestCase):
    def functions(self):
        pattern = re.compile(
            r"create\s+or\s+replace\s+function\s+"
            r"(private|public)\.(\w+)\s*\((.*?)\)\s*returns\s+"
            r"([\w%]+(?:\s+\w+)?)\s*(.*?)\bas\s+\$\$",
            re.IGNORECASE | re.DOTALL,
        )
        return [
            {
                "schema": m.group(1).lower(),
                "name": m.group(2).lower(),
                "attrs": m.group(5).lower(),
            }
            for m in pattern.finditer(SQL)
        ]

    def test_all_functions_hardened(self):
        funcs = self.functions()
        self.assertGreaterEqual(len(funcs), 12)
        for fn in funcs:
            self.assertIn(
                "set search_path = ''", fn["attrs"], fn["name"]
            )
            # Pure functions (math / text cleaning) need no definer
            # rights; every guard/RPC must be security definer.
            if fn["name"] not in ("is_valid_ayah", "clean_display_name"):
                self.assertIn(
                    "security definer", fn["attrs"], fn["name"]
                )
            # EXECUTE revoked from public and anon for every function.
            self.assertRegex(
                SQL_LOWER,
                rf"revoke\s+all\s+on\s+function\s+"
                rf"{fn['schema']}\.{fn['name']}\([^)]*\)\s+from\s+public",
            )
            self.assertRegex(
                SQL_LOWER,
                rf"revoke\s+all\s+on\s+function\s+"
                rf"{fn['schema']}\.{fn['name']}\([^)]*\)\s+from\s+anon",
            )

    def test_public_rpcs_exist_and_grant_authenticated_only(self):
        for rpc in (
            "create_family",
            "accept_family_invite",
            "delete_my_account",
            "grant_progress_consent",
            "confirm_progress_consent",
            "revoke_progress_consent",
        ):
            self.assertIn(f"function public.{rpc}(", SQL_LOWER)
            self.assertRegex(
                SQL_LOWER,
                rf"grant\s+execute\s+on\s+function\s+public\.{rpc}"
                rf"\([^)]*\)\s+to\s+authenticated",
            )
        # No other public functions: helpers stay in private schema.
        public_funcs = {
            f["name"] for f in self.functions() if f["schema"] == "public"
        }
        self.assertEqual(
            public_funcs,
            {"create_family", "accept_family_invite",
             "delete_my_account", "grant_progress_consent",
             "confirm_progress_consent", "revoke_progress_consent"},
        )

    def test_invite_redemption_is_not_an_oracle(self):
        # Unknown, expired, exhausted, and malformed codes all raise
        # the same generic error; only the hash is compared.
        self.assertGreaterEqual(
            SQL_LOWER.count("invalid or expired invite"), 2
        )
        self.assertIn(
            "encode(sha256(convert_to(p_code, 'utf8')), 'hex')",
            SQL_LOWER,
        )
        self.assertIn("for update", SQL_LOWER)
        # A removed guardian's pre-made invites must not redeem:
        # redemption requires the creator to still be a guardian.
        self.assertRegex(
            SQL_LOWER,
            r"m\.profile_id\s*=\s*i\.created_by\s+and\s+"
            r"m\.role\s*=\s*'guardian'",
        )

    def test_caps_present(self):
        self.assertRegex(SQL_LOWER, r">=\s*50\s+then")   # members/family
        self.assertRegex(SQL_LOWER, r">=\s*10\s+then")   # families/guardian
        self.assertIn("pg_advisory_xact_lock", SQL_LOWER)

    def test_guard_triggers_present(self):
        for trigger in (
            "on_auth_user_created",
            "family_members_guard_insert",
            "family_members_guard_update",
            "family_members_guard_last_guardian",
            "member_progress_guard",
            "families_guard_update",
            "family_invites_guard_update",
            "member_progress_consent_guard",
            "family_progress_consents_purge_progress",
            "family_members_seat_change_guard",
        ):
            self.assertIn(f"create trigger {trigger}", SQL_LOWER)
        # Points/target are guardian-controlled.
        self.assertIn(
            "points and wird target are set by a guardian", SQL_LOWER
        )
        # Linking an arbitrary profile via UPDATE is blocked.
        self.assertIn("linking an account requires an invite", SQL_LOWER)


class CheckConstraintParityTest(unittest.TestCase):
    def test_progress_ranges_mirror_flutter(self):
        family_dart = (ROOT / "app/lib/family.dart").read_text(
            encoding="utf-8"
        )
        self.assertIn("totalAyahs = 6236", family_dart)
        self.assertIn("maxPoints = 10000000", family_dart)
        self.assertGreaterEqual(
            SQL_LOWER.count("between 0 and 6236"), 3
        )
        self.assertIn("between 0 and 10000000", SQL_LOWER)
        self.assertIn("between 1 and 120", SQL_LOWER)       # age
        self.assertIn("between 1 and 40", SQL_LOWER)        # names
        self.assertIn("between 1 and 60", SQL_LOWER)        # family name

    def test_ayah_counts_match_flutter_exactly(self):
        # Single definition lives in quran_data.dart (package v);
        # local_store.ayahCounts is only an alias of it.
        dart = (ROOT / "app/lib/quran_data.dart").read_text(
            encoding="utf-8"
        )
        dart_list = re.search(
            r"hafsAyahCounts\s*=\s*<int>\[(.*?)\];", dart, re.DOTALL
        ).group(1)
        dart_counts = [int(n) for n in re.findall(r"\d+", dart_list)]
        sql_array = re.search(
            r"array\[(.*?)\]\)\[p_surah\]", SQL_LOWER, re.DOTALL
        ).group(1)
        sql_counts = [int(n) for n in re.findall(r"\d+", sql_array)]
        self.assertEqual(sql_counts, dart_counts)
        self.assertEqual(len(sql_counts), 114)
        self.assertEqual(sum(sql_counts), 6236)

    def test_invite_constraints(self):
        self.assertIn("code_hash ~ '^[0-9a-f]{64}$'", SQL_LOWER)
        self.assertIn("max_uses between 1 and 10", SQL_LOWER)
        self.assertIn("uses between 0 and max_uses", SQL_LOWER)
        self.assertIn("interval '7 days'", SQL_LOWER)

    def test_reading_state_half_null_pair_rejected(self):
        self.assertIn(
            "(last_surah is null) = (last_ayah is null)", SQL_LOWER
        )

    def test_guardian_must_have_account(self):
        self.assertIn(
            "check (role = 'child' or profile_id is not null)",
            SQL_LOWER,
        )

    def test_one_seat_per_profile_per_family(self):
        self.assertRegex(
            SQL_LOWER,
            r"create\s+unique\s+index\s+"
            r"family_members_one_seat_per_profile",
        )


class ConsentContractTest(unittest.TestCase):
    """Migration 5: no child progress sharing without consent."""

    def test_stated_minor_never_becomes_guardian(self):
        self.assertIn(
            "guardian seat requires an adult stated age", SQL_LOWER)
        self.assertIn("new.role = 'guardian'", SQL_LOWER)

    def test_consent_table_shape(self):
        self.assertIn(
            "create table public.family_progress_consents", SQL_LOWER
        )
        self.assertIn("scope = 'progress_summary'", SQL_LOWER)
        self.assertIn("consent_version between 1 and 1000", SQL_LOWER)
        # Confirmation pair is both-null or both-set, and the
        # confirmer is never the grantor (two distinct people).
        self.assertIn(
            "guardian_confirmed_by <> granted_by", SQL_LOWER
        )

    def test_progress_guard_requires_active_consent(self):
        self.assertIn(
            "progress sharing requires active guardian consent",
            SQL_LOWER,
        )
        # The guard locks seat and consent rows so a push cannot
        # race past a concurrent revocation.
        self.assertGreaterEqual(SQL_LOWER.count("for share"), 2)

    def test_revocation_purges_summary(self):
        self.assertRegex(
            SQL_LOWER,
            r"delete\s+from\s+public\.member_progress\s+p\s+"
            r"where\s+p\.member_id\s*=\s*old\.member_id",
        )

    def test_guardian_cannot_consent_for_linked_account(self):
        # Linked seat: grant requires the seat holder themselves.
        self.assertIn("v_member.profile_id <> v_uid", SQL_LOWER)
        # One generic error: the consent RPCs are not seat oracles.
        self.assertGreaterEqual(
            SQL_LOWER.count("consent not allowed"), 6
        )

    def test_preexisting_child_summaries_purged_at_apply(self):
        # Summaries written under migrations 1-3 have no consent
        # row by definition; applying migration 5 must purge
        # child summaries, not leave them visible to guardians.
        self.assertRegex(
            SQL_LOWER,
            r"delete\s+from\s+public\.member_progress\s+p\s+"
            r"using\s+public\.family_members\s+m\s+"
            r"where\s+m\.id\s*=\s*p\.member_id\s+"
            r"and\s+m\.role\s*=\s*'child'",
        )

    def test_seat_change_fails_closed(self):
        self.assertIn(
            "after update of role, profile_id, age_years", SQL_LOWER
        )


class GuardianAdvisoryLockTest(unittest.TestCase):
    """Migration 6: last-guardian checks serialized per family.

    Static proof only: these tests pin the lock's presence, its key,
    and its position before the guardian re-check in the final
    definition of each guard function. They cannot prove concurrent
    behaviour; that needs two simultaneous sessions on staging.
    """

    LOCK = "pg_advisory_xact_lock(\n      hashtextextended(" \
           "old.family_id::text, 0))"

    def final_function_body(self, name):
        # Body of the LAST definition wins (create or replace), so a
        # later migration silently dropping the lock fails here.
        matches = list(re.finditer(
            rf"create\s+or\s+replace\s+function\s+private\.{name}\(\)"
            rf".*?as\s+\$\$(.*?)\$\$;",
            SQL, re.IGNORECASE | re.DOTALL,
        ))
        self.assertTrue(matches, name)
        return matches[-1].group(1).lower()

    def test_migration_6_is_lock_only(self):
        migration_6 = next(
            p for p in MIGRATIONS
            if p.name
            == "20261220160500_family_guardian_advisory_lock.sql"
        )
        body = strip_comments(
            migration_6.read_text(encoding="utf-8")).lower()
        # No schema surface change: no tables, policies, triggers,
        # or table grants ride along with the lock.
        for banned in ("create table", "create policy",
                       "create trigger", "alter table",
                       "drop "):
            self.assertNotIn(banned, body)
        self.assertNotRegex(
            body, r"grant\s+(select|insert|update|delete)")

    def test_demotion_locks_before_guardian_count(self):
        body = self.final_function_body("guard_family_member_update")
        lock_at = body.index(self.LOCK)
        # Migration 11's promotion cap counts guardians earlier in
        # the same function; the demotion count is the one after
        # the family lock.
        count_at = body.index("select count(*)", lock_at)
        raise_at = body.index("cannot demote the last guardian")
        self.assertLess(lock_at, count_at)
        self.assertLess(count_at, raise_at)
        # Lock only on the demotion path, keyed by the family.
        self.assertIn(
            "if old.role = 'guardian' and new.role = 'child' then",
            body,
        )
        self.assertLess(
            body.index("old.role = 'guardian'"), lock_at)
        # Pre-existing protections survive the replacement verbatim.
        self.assertIn(
            "family member cannot move between families", body)
        self.assertIn(
            "linking an account requires an invite", body)
        self.assertIn("m.role = 'guardian'", body)
        self.assertIn("<= 1", body)

    def test_delete_locks_before_guardian_existence_check(self):
        body = self.final_function_body("guard_last_guardian_delete")
        lock_at = body.index(self.LOCK)
        # The deciding re-checks all sit after the lock: family
        # still exists, no guardian remains, then reject or remove
        # the orphaned family (account deletion never blocked).
        not_exists_at = body.index("not exists")
        raise_at = body.index("cannot remove the last guardian")
        delete_family_at = body.index(
            "delete from public.families")
        self.assertLess(lock_at, not_exists_at)
        self.assertLess(not_exists_at, raise_at)
        self.assertLess(raise_at, delete_family_at)
        self.assertIn("old.role = 'guardian'", body)
        self.assertIn("m.role = 'guardian'", body)
        self.assertIn(
            "select 1 from public.profiles", body)

    def test_one_lock_domain_per_family(self):
        # Insert guard (migration 3), demotion, and seat deletion
        # must share the exact key expression, or demote-vs-delete
        # and insert-vs-demote races reopen.
        keys = re.findall(
            r"hashtextextended\((?:new|old)\.family_id::text, 0\)",
            SQL_LOWER,
        )
        self.assertGreaterEqual(len(keys), 3)
        # Transaction-scoped only: a session lock would leak across
        # pooled connections, and no manual unlock may appear.
        self.assertNotIn("pg_advisory_lock(", SQL_LOWER)
        self.assertNotIn("pg_advisory_unlock", SQL_LOWER)

    def test_replaced_functions_stay_hardened(self):
        last = strip_comments(next(
            p for p in MIGRATIONS
            if p.name
            == "20261220160500_family_guardian_advisory_lock.sql"
        ).read_text(encoding="utf-8")).lower()
        for name in ("guard_family_member_update",
                     "guard_last_guardian_delete"):
            self.assertIn(f"function private.{name}()", last)
            self.assertRegex(
                last,
                rf"revoke\s+all\s+on\s+function\s+private\.{name}"
                rf"\(\)\s+from\s+public",
            )
            self.assertRegex(
                last,
                rf"revoke\s+all\s+on\s+function\s+private\.{name}"
                rf"\(\)\s+from\s+anon",
            )
            self.assertRegex(
                last,
                rf"grant\s+execute\s+on\s+function\s+private\.{name}"
                rf"\(\)\s+to\s+authenticated",
            )
        self.assertEqual(last.count("security definer"), 2)
        self.assertEqual(last.count("set search_path = ''"), 2)


class ConsentAgeTransitionTest(unittest.TestCase):
    """Migration 7: clearing/raising a linked minor's stated age
    must not activate an unconfirmed consent."""

    def final_seat_change_body(self):
        matches = list(re.finditer(
            r"create\s+or\s+replace\s+function\s+"
            r"private\.guard_member_seat_change\(\)"
            r".*?as\s+\$\$(.*?)\$\$;",
            SQL, re.IGNORECASE | re.DOTALL,
        ))
        self.assertTrue(matches)
        return matches[-1].group(1).lower()

    def test_migration_7_is_function_only(self):
        migration_7 = next(
            p for p in MIGRATIONS
            if p.name
            == "20261220183000_family_consent_age_transition.sql"
        )
        body = strip_comments(
            migration_7.read_text(encoding="utf-8")).lower()
        for banned in ("create table", "create policy",
                       "create trigger", "alter table",
                       "drop "):
            self.assertNotIn(banned, body)
        self.assertNotRegex(
            body, r"grant\s+(select|insert|update|delete)")
        self.assertEqual(body.count("security definer"), 1)
        self.assertEqual(body.count("set search_path = ''"), 1)

    def test_unconfirmed_minor_age_clear_deletes_consent(self):
        body = self.final_seat_change_body()
        # Linked seat, stated minor age cleared or raised to
        # adult, consent without guardian confirmation: the
        # consent row is deleted (purge trigger drops summary).
        self.assertIn("old.age_years is not null and old.age_years < 18",
                      body)
        self.assertIn(
            "(new.age_years is null or new.age_years >= 18)", body)
        self.assertIn("c.guardian_confirmed_by is null", body)
        self.assertIn(
            "delete from public.family_progress_consents", body)
        # Migration-5 protections survive the replacement.
        self.assertIn("guardian seat requires an adult stated age",
                      body)
        self.assertIn("old.role = 'guardian'", body)
        self.assertIn(
            "old.profile_id is not null and new.profile_id is null",
            body)


class ConsentRegrantPurgeTest(unittest.TestCase):
    """Migration 8: a fresh grant by a linked minor resets
    guardian confirmation, so the summary shared under the
    earlier confirmed consent must be purged in the same
    transaction instead of staying visible with no active
    consent."""

    def final_grant_body(self):
        matches = list(re.finditer(
            r"create\s+or\s+replace\s+function\s+"
            r"public\.grant_progress_consent\(\s*"
            r"p_member_id uuid,\s*p_consent_version int\s*\)"
            r".*?as\s+\$\$(.*?)\$\$;",
            SQL, re.IGNORECASE | re.DOTALL,
        ))
        self.assertTrue(matches)
        return matches[-1].group(1).lower()

    def test_migration_8_is_function_only(self):
        last = next(
            p for p in MIGRATIONS
            if p.name
            == "20261220220000_family_consent_regrant_purge.sql"
        )
        body = strip_comments(
            last.read_text(encoding="utf-8")).lower()
        for banned in ("create table", "create policy",
                       "create trigger", "alter table",
                       "drop "):
            self.assertNotIn(banned, body)
        self.assertNotRegex(
            body, r"grant\s+(select|insert|update|delete)")
        self.assertEqual(body.count("security definer"), 1)
        self.assertEqual(body.count("set search_path = ''"), 1)

    def test_regrant_by_linked_minor_purges_summary(self):
        body = self.final_grant_body()
        # Confirmation reset happens in the upsert, then the
        # pending-basis purge deletes the shared summary.
        reset_at = body.index("guardian_confirmed_by = null")
        purge_at = body.index(
            "delete from public.member_progress")
        self.assertLess(reset_at, purge_at)
        self.assertIn("v_member.profile_id is not null", body)
        self.assertIn("v_member.age_years < 18", body)
        self.assertIn("p.member_id = v_member.id", body)
        # Migration-5 caller rules survive the replacement: a
        # guardian still cannot consent for a linked account,
        # and a managed adult seat still cannot be consented for.
        self.assertIn("v_member.profile_id <> v_uid", body)
        self.assertIn("v_member.age_years >= 18", body)
        self.assertIn("private.is_family_guardian", body)


class DefinerGuardApiDetectionTest(unittest.TestCase):
    """Migration 9: API-write detection inside SECURITY DEFINER
    trigger functions must not use current_user.

    Inside a definer function current_user is the function OWNER
    (postgres when migrations are applied the documented way), so
    the migrations 3/5/6 guards keyed on
    current_user = 'authenticated' never fired for direct API
    writes: invite-only linking, guardian-controlled points,
    family-creator and invite immutability, and the child-consent
    progress guard were all dead server-side. The final body of
    every such guard must key on auth.uid() (the JWT subject,
    unaffected by definer execution; null for service_role/admin
    paths, which stay exempt) and must not mention current_user.
    """

    GUARDS = (
        "guard_family_member_update",
        "guard_member_progress",
        "guard_family_update",
        "guard_invite_update",
        "guard_member_progress_consent",
    )

    def final_body(self, name):
        matches = list(re.finditer(
            r"create\s+or\s+replace\s+function\s+"
            rf"private\.{name}\(\)"
            r".*?as\s+\$\$(.*?)\$\$;",
            SQL, re.IGNORECASE | re.DOTALL,
        ))
        self.assertTrue(matches, name)
        return matches[-1].group(1).lower()

    def test_no_guard_keys_on_current_user(self):
        for name in self.GUARDS:
            body = self.final_body(name)
            self.assertNotIn("current_user", body, name)
            self.assertIn("auth.uid() is not null", body, name)

    def test_guard_protections_survive(self):
        self.assertIn(
            "linking an account requires an invite",
            self.final_body("guard_family_member_update"))
        self.assertIn(
            "points and wird target are set by a guardian",
            self.final_body("guard_member_progress"))
        self.assertIn(
            "family creator cannot change",
            self.final_body("guard_family_update"))
        self.assertIn(
            "progress sharing requires active guardian consent",
            self.final_body("guard_member_progress_consent"))

    def test_invite_rows_immutable_except_redemption_increment(self):
        # A guardian could otherwise reset uses, extend expiry, or
        # swap role/code_hash on a leaked invite; the only API-era
        # mutation left is the accept RPC's uses = uses + 1.
        body = self.final_body("guard_invite_update")
        for field in ("code_hash", "role", "max_uses", "expires_at",
                      "created_at"):
            self.assertIn(f"new.{field} is distinct from old.{field}",
                          body)
        self.assertIn("new.uses <> old.uses + 1", body)

    def test_invite_insert_guard_forces_server_clock(self):
        # Direct insert could future-date created_at so the
        # 7-day expiry CHECK measured from a forged start.
        body = self.final_body("guard_invite_insert")
        self.assertIn("new.created_at := now()", body)
        self.assertIn("new.uses := 0", body)
        self.assertIn(
            "create trigger family_invites_guard_insert", SQL_LOWER)

    def test_migration_13_is_last(self):
        self.assertEqual(
            MIGRATIONS[-1].name,
            "20261221020000_family_invisible_name_chars.sql",
        )


class DocsTest(unittest.TestCase):
    def test_readme_documents_manual_apply_and_limits(self):
        readme = (SUPABASE / "README.md").read_text(encoding="utf-8")
        for needle in (
            "isghaa",
            "service_role",
            "delete_my_account",
            "مطبقة على مشروع",
            "RLS-REAL-USERS.md",
        ):
            self.assertIn(needle, readme)

    def test_verify_sql_is_read_only(self):
        verify = (SUPABASE / "verify.sql").read_text(
            encoding="utf-8"
        ).lower()
        body = strip_comments(verify)
        for banned in ("insert ", "update ", "delete ", "drop ",
                       "alter ", "create ", "grant ", "revoke "):
            self.assertNotIn(banned, body)


if __name__ == "__main__":
    unittest.main()
