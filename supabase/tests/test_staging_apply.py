"""Local fake tests for supabase/scripts/staging_apply.py.

No database, no network: a fake psql runner records calls and returns
canned probe/history/verify output. These tests prove the safety
gates (dry-run default, explicit confirmation, fingerprint, drift /
gap / partial-state refusal, secret redaction) and the apply
ordering — they do NOT prove the migrations run on real Postgres or
that RLS behaves live; that needs the staging run in STAGING.md plus
tests/rls_isolation.sql.
"""

import hashlib
import importlib.util
import io
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SUPABASE = ROOT / "supabase"
SCRIPT = SUPABASE / "scripts" / "staging_apply.py"

spec = importlib.util.spec_from_file_location("staging_apply", SCRIPT)
sa = importlib.util.module_from_spec(spec)
sys.modules["staging_apply"] = sa  # dataclasses resolve via sys.modules
spec.loader.exec_module(sa)

MIGRATIONS = sa.load_migrations(SUPABASE / "migrations")

# Obviously-fake connection values; tests assert they never leak into
# argv or output.
FAKE_ENV = {
    "PGHOST": "db.fake-staging.invalid",
    "PGPORT": "5432",
    "PGDATABASE": "postgres",
    "PGUSER": "postgres.fake",
    "PGPASSWORD": "fake-password-not-real",
    "ISGHAA_TARGET_ENV": "staging",
}


def probe_output(history_exists=False, existing_tables=0,
                 existing_policies=0, roles_ok=True):
    rows = {
        "server_version": "15.6",
        "roles_ok": str(roles_ok).lower(),
        "auth_users": "true",
        "auth_uid_fn": "true",
        "history_exists": str(history_exists).lower(),
        "existing_tables": str(existing_tables),
        "existing_policies": str(existing_policies),
        "can_create_public": "true",
        "can_trigger_auth": "true",
    }
    return "".join(f"{k}\t{v}\n" for k, v in rows.items())


def history_output(applied):
    return "".join(
        f"{m.version}\t{m.name}\t{m.sha256}\n" for m in applied)


def verify_output(fail=None):
    names = [
        "tables_present", "rls_enabled_all", "policies_exact",
        "policies_authenticated_only", "no_permissive_policies",
        "anon_no_table_grants", "authenticated_grants_exact",
        "rpcs_hardened", "anon_cannot_execute_rpcs",
        "private_helpers_present", "private_schema_closed_to_anon",
        "triggers_present", "auth_signup_trigger", "fk_delete_rules",
    ]
    return "".join(
        f"{n}\t{'f' if n == fail else 't'}\tdetail-{n}\n"
        for n in names)


class FakeRunner:
    """Stands in for psql; routes on the marker comment in the SQL."""

    def __init__(self, applied=(), history_exists=None,
                 existing_tables=0, existing_policies=0,
                 verify_fail=None, fail_marker=None):
        self.calls = []  # (argv, env, sql)
        self.applied = list(applied)
        self.history_exists = bool(applied) if history_exists is None \
            else history_exists
        self.existing_tables = existing_tables
        self.existing_policies = existing_policies
        self.verify_fail = verify_fail
        self.fail_marker = fail_marker

    def __call__(self, argv, env, sql):
        self.calls.append((list(argv), dict(env), sql))
        if self.fail_marker and self.fail_marker in sql:
            return 1, "", (
                f"psql: error: connection to {FAKE_ENV['PGHOST']} "
                f"as {FAKE_ENV['PGUSER']} password "
                f"{FAKE_ENV['PGPASSWORD']} failed")
        if "isghaa_probe" in sql:
            return 0, probe_output(
                self.history_exists, self.existing_tables,
                self.existing_policies), ""
        if "isghaa_history" in sql:
            return 0, history_output(self.applied), ""
        if "isghaa_verify" in sql:
            return 0, verify_output(self.verify_fail), ""
        if "isghaa_apply:" in sql:
            version = re.search(r"isghaa_apply:(\d{14})", sql).group(1)
            self.applied.append(
                next(m for m in MIGRATIONS if m.version == version))
            self.history_exists = True
            return 0, "", ""
        if "isghaa_bootstrap" in sql:
            self.history_exists = True
            return 0, "", ""
        raise AssertionError(f"unexpected SQL sent to fake psql: {sql[:80]}")

    @property
    def sql_sent(self):
        return [sql for _, _, sql in self.calls]

    def writes(self):
        return [s for s in self.sql_sent
                if "isghaa_apply:" in s or "isghaa_bootstrap" in s]


LAST_ERR = ""


def run_main(argv, env=None, runner=None):
    global LAST_ERR
    import contextlib
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stderr(err):
        rc = sa.main(argv, env=dict(FAKE_ENV if env is None else env),
                     runner=runner or FakeRunner(), out=out)
    LAST_ERR = err.getvalue()
    return rc, out.getvalue()


def apply_argv(env=FAKE_ENV):
    return ["--apply", "--confirm", sa.CONFIRM_PHRASE,
            "--confirm-target", sa.target_fingerprint(env)]


class DryRunTest(unittest.TestCase):
    def test_default_is_dry_run_and_never_connects(self):
        runner = FakeRunner()
        rc, out = run_main([], runner=runner)
        self.assertEqual(rc, 0)
        self.assertEqual(runner.calls, [])
        self.assertIn("DRY-RUN", out)
        for m in MIGRATIONS:
            self.assertIn(f"{m.version}_{m.name}.sql", out)
        # Plan is in migration order.
        positions = [out.index(m.version) for m in MIGRATIONS]
        self.assertEqual(positions, sorted(positions))

    def test_dry_run_needs_no_env(self):
        rc, _ = run_main([], env={})
        self.assertEqual(rc, 0)


class PreflightTest(unittest.TestCase):
    def make_dir(self, tmp, files):
        d = Path(tmp)
        for name, content in files.items():
            (d / name).write_text(content, encoding="utf-8")
        return d

    def test_rejects_bad_filename_and_empty_and_duplicates(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            d = self.make_dir(tmp, {"001_init.sql": "select 1;"})
            with self.assertRaises(sa.StagingError):
                sa.load_migrations(d)
        with tempfile.TemporaryDirectory() as tmp:
            d = self.make_dir(
                tmp, {"20261219150100_a.sql": "  \n"})
            with self.assertRaises(sa.StagingError):
                sa.load_migrations(d)

    def test_rejects_secrets_txn_control_and_meta_commands(self):
        import tempfile
        bad_bodies = [
            # Built dynamically so this file contains no secret shape.
            "select '" + "sbp_" + "0123456789abcdef';",
            "begin;\nselect 1;\ncommit;",
            "\\connect otherdb\nselect 1;",
        ]
        for body in bad_bodies:
            with tempfile.TemporaryDirectory() as tmp:
                d = self.make_dir(
                    tmp, {"20261219150100_a.sql": body})
                with self.assertRaises(sa.StagingError, msg=body):
                    sa.load_migrations(d)

    def test_real_migrations_pass_preflight_in_order(self):
        self.assertEqual(len(MIGRATIONS), 10)
        versions = [m.version for m in MIGRATIONS]
        self.assertEqual(versions, sorted(versions))
        for m in MIGRATIONS:
            self.assertEqual(
                m.sha256,
                hashlib.sha256(m.path.read_bytes()).hexdigest())


class PlanTest(unittest.TestCase):
    def applied_dict(self, migrations):
        return {m.version: (m.name, m.sha256) for m in migrations}

    def test_empty_history_plans_everything(self):
        self.assertEqual(sa.plan(MIGRATIONS, {}), MIGRATIONS)

    def test_prefix_applied_plans_suffix_only(self):
        pending = sa.plan(MIGRATIONS,
                          self.applied_dict(MIGRATIONS[:2]))
        self.assertEqual(pending, MIGRATIONS[2:])

    def test_all_applied_plans_nothing(self):
        self.assertEqual(
            sa.plan(MIGRATIONS, self.applied_dict(MIGRATIONS)), [])

    def test_checksum_drift_refused(self):
        applied = self.applied_dict(MIGRATIONS[:1])
        applied[MIGRATIONS[0].version] = (MIGRATIONS[0].name, "0" * 64)
        with self.assertRaises(sa.StagingError):
            sa.plan(MIGRATIONS, applied)

    def test_unknown_applied_version_refused(self):
        with self.assertRaises(sa.StagingError):
            sa.plan(MIGRATIONS,
                    {"19990101000000": ("ghost", "0" * 64)})

    def test_gap_refused(self):
        with self.assertRaises(sa.StagingError):
            sa.plan(MIGRATIONS, self.applied_dict(MIGRATIONS[1:2]))

    def test_name_drift_refused(self):
        applied = {MIGRATIONS[0].version:
                   ("renamed", MIGRATIONS[0].sha256)}
        with self.assertRaises(sa.StagingError):
            sa.plan(MIGRATIONS, applied)


class ApplyGateTest(unittest.TestCase):
    def test_apply_requires_staging_env(self):
        env = dict(FAKE_ENV, ISGHAA_TARGET_ENV="production")
        runner = FakeRunner()
        rc, _ = run_main(apply_argv(env), env=env, runner=runner)
        self.assertEqual(rc, 2)
        self.assertEqual(runner.calls, [])  # refused before connecting

    def test_apply_requires_exact_confirm_phrase(self):
        runner = FakeRunner()
        rc, _ = run_main(
            ["--apply", "--confirm", "yes",
             "--confirm-target", sa.target_fingerprint(FAKE_ENV)],
            runner=runner)
        self.assertEqual(rc, 2)
        self.assertEqual(runner.calls, [])

    def test_apply_requires_matching_fingerprint(self):
        runner = FakeRunner()
        rc, _ = run_main(
            ["--apply", "--confirm", sa.CONFIRM_PHRASE,
             "--confirm-target", "deadbeef0000"], runner=runner)
        self.assertEqual(rc, 2)
        self.assertEqual(runner.calls, [])

    def test_missing_connection_env_refused(self):
        runner = FakeRunner()
        rc, _ = run_main(["--check-db"], env={}, runner=runner)
        self.assertEqual(rc, 2)
        self.assertEqual(runner.calls, [])


class ApplyFlowTest(unittest.TestCase):
    def test_check_db_is_read_only_and_prints_fingerprint(self):
        runner = FakeRunner()
        rc, out = run_main(["--check-db"], runner=runner)
        self.assertEqual(rc, 0)
        self.assertEqual(runner.writes(), [])
        self.assertIn(sa.target_fingerprint(FAKE_ENV), out)
        self.assertNotIn(FAKE_ENV["PGHOST"], out)
        self.assertNotIn(FAKE_ENV["PGPASSWORD"], out)

    def test_apply_fresh_db_bootstraps_then_applies_in_order(self):
        runner = FakeRunner()
        rc, out = run_main(apply_argv(), runner=runner)
        self.assertEqual(rc, 0, out)
        writes = runner.writes()
        self.assertIn("isghaa_bootstrap", writes[0])
        applied_versions = [
            re.search(r"isghaa_apply:(\d{14})", s).group(1)
            for s in writes[1:]]
        self.assertEqual(applied_versions,
                         [m.version for m in MIGRATIONS])
        for sql, migration in zip(writes[1:], MIGRATIONS):
            # One transaction: advisory lock, guard, migration body,
            # history insert, commit.
            self.assertIn("begin;", sql)
            self.assertIn("pg_advisory_xact_lock", sql)
            self.assertIn(migration.sql.strip()[:60], sql)
            self.assertIn("insert into private.isghaa_migration_history",
                          sql)
            self.assertIn(migration.sha256, sql)
            self.assertTrue(sql.rstrip().endswith("commit;"))
        self.assertIn("post-apply verify", out)
        self.assertNotIn(FAKE_ENV["PGPASSWORD"], out)
        self.assertNotIn(FAKE_ENV["PGHOST"], out)

    def test_apply_rerun_is_idempotent_no_ddl(self):
        runner = FakeRunner(applied=MIGRATIONS)
        rc, out = run_main(apply_argv(), runner=runner)
        self.assertEqual(rc, 0, out)
        self.assertEqual(runner.writes(), [])
        self.assertIn("nothing to apply", out)

    def test_apply_partial_history_applies_only_pending(self):
        runner = FakeRunner(applied=MIGRATIONS[:1],
                            existing_tables=8, existing_policies=0)
        rc, _ = run_main(apply_argv(), runner=runner)
        self.assertEqual(rc, 0)
        versions = [re.search(r"isghaa_apply:(\d{14})", s).group(1)
                    for s in runner.writes()]
        self.assertEqual(versions,
                         [m.version for m in MIGRATIONS[1:]])

    def test_partial_state_without_history_refused(self):
        # Schema objects exist but no history: applied by another
        # route. Must refuse, with zero writes.
        runner = FakeRunner(existing_tables=8, existing_policies=21)
        rc, _ = run_main(apply_argv(), runner=runner)
        self.assertEqual(rc, 2)
        self.assertEqual(runner.writes(), [])

    def test_verify_failure_after_apply_is_reported(self):
        runner = FakeRunner(verify_fail="policies_exact")
        rc, out = run_main(apply_argv(), runner=runner)
        self.assertEqual(rc, 1)
        self.assertIn("[FAIL] policies_exact", out)
        self.assertIn("VERIFY FAILED", out)

    def test_psql_error_is_redacted(self):
        runner = FakeRunner(fail_marker="isghaa_probe")
        rc, _ = run_main(["--check-db"], runner=runner)
        self.assertEqual(rc, 2)
        self.assertNotIn(FAKE_ENV["PGPASSWORD"], LAST_ERR)
        self.assertNotIn(FAKE_ENV["PGHOST"], LAST_ERR)
        self.assertNotIn(FAKE_ENV["PGUSER"], LAST_ERR)


class VerifyTest(unittest.TestCase):
    def test_verify_passes_when_history_and_checks_ok(self):
        runner = FakeRunner(applied=MIGRATIONS)
        rc, out = run_main(["--verify"], runner=runner)
        self.assertEqual(rc, 0, out)
        self.assertIn("[PASS] history_matches_repo", out)
        self.assertEqual(runner.writes(), [])

    def test_verify_fails_on_empty_db(self):
        runner = FakeRunner()
        rc, out = run_main(["--verify"], runner=runner)
        self.assertEqual(rc, 1)
        self.assertIn("[FAIL] history_matches_repo", out)

    def test_verify_reports_partial_state_instead_of_refusing(self):
        # Objects exist, no history (manual apply): verify must
        # inspect and FAIL, not refuse like --apply does.
        runner = FakeRunner(existing_tables=8, existing_policies=21)
        rc, out = run_main(["--verify"], runner=runner)
        self.assertEqual(rc, 1)
        self.assertIn("history table missing", out)
        self.assertEqual(runner.writes(), [])

    def test_verify_sql_covers_contract(self):
        sql = sa.verify_sql()
        for needle in ("relrowsecurity", "pg_policies",
                       "role_table_grants", "prosecdef",
                       "has_function_privilege('anon'",
                       "on_auth_user_created", "SET NULL"):
            self.assertIn(needle, sql)
        self.assertEqual(len(sa.EXPECTED_POLICIES), 24)
        self.assertEqual(len(sa.EXPECTED_GRANTS), 39)
        # Verify compares array_agg(... order by ...) to these
        # literals, so both must already be in sorted order.
        self.assertEqual(sa.EXPECTED_POLICIES,
                         tuple(sorted(sa.EXPECTED_POLICIES)))
        self.assertEqual(sa.EXPECTED_GRANTS,
                         tuple(sorted(sa.EXPECTED_GRANTS)))
        # Read-only: no DML/DDL statement starts (string literals
        # like 'create_family' must not false-positive).
        body = re.sub(r"--[^\n]*", "", sql)
        self.assertIsNone(re.search(
            r"(?im)^\s*(insert|update|delete|drop|alter|create|"
            r"grant|revoke|truncate)\b", body))


class ConstantsMatchMigrationsTest(unittest.TestCase):
    """The verify constants must not drift from migrations 2+4+5."""

    def test_policies_and_grants_match_migrations_2_4_5(self):
        sql = "\n".join(
            (SUPABASE / "migrations" / name).read_text(encoding="utf-8")
            for name in ("20261219150200_rls_policies.sql",
                         "20261219210000_plan_stats_sync.sql",
                         "20261219221500_family_progress_consent.sql"))
        policies = {
            f"{table}:{name}:{cmd.upper()}"
            for name, table, cmd in re.findall(
                r"create\s+policy\s+(\w+)\s+on\s+public\.(\w+)\s+"
                r"for\s+(\w+)", sql, re.IGNORECASE)
        }
        self.assertEqual(policies, set(sa.EXPECTED_POLICIES))
        grants = set()
        for privs, table in re.findall(
                r"grant\s+([\w,\s]+?)\s+on\s+public\.(\w+)\s+"
                r"to\s+authenticated\s*;", sql, re.IGNORECASE):
            for priv in privs.split(","):
                grants.add(f"{table}:{priv.strip().upper()}")
        self.assertEqual(grants, set(sa.EXPECTED_GRANTS))

    def test_tables_functions_triggers_match_migrations(self):
        sql = "\n".join(m.sql for m in MIGRATIONS)
        tables = set(re.findall(r"create\s+table\s+public\.(\w+)", sql))
        self.assertEqual(tables, set(sa.EXPECTED_TABLES))
        private_fns = set(re.findall(
            r"create\s+or\s+replace\s+function\s+private\.(\w+)", sql))
        self.assertEqual(private_fns,
                         set(sa.EXPECTED_PRIVATE_FUNCTIONS))
        triggers = set(re.findall(r"create\s+trigger\s+(\w+)", sql))
        self.assertEqual(triggers, set(sa.EXPECTED_TRIGGERS))
        rpcs = set(re.findall(
            r"create\s+or\s+replace\s+function\s+public\.(\w+)", sql))
        self.assertEqual(rpcs, set(sa.EXPECTED_RPCS))


class SecretHygieneTest(unittest.TestCase):
    def test_psql_argv_carries_no_connection_values(self):
        argv = " ".join(sa.psql_argv())
        for value in FAKE_ENV.values():
            self.assertNotIn(value, argv)

    def test_remote_target_defaults_to_tls(self):
        env = sa.psql_env(dict(FAKE_ENV))
        self.assertEqual(env["PGSSLMODE"], "require")
        local = sa.psql_env({"PGHOST": "127.0.0.1"})
        self.assertNotIn("PGSSLMODE", local)
        explicit = sa.psql_env(dict(FAKE_ENV, PGSSLMODE="verify-full"))
        self.assertEqual(explicit["PGSSLMODE"], "verify-full")

    def test_fingerprint_hides_target_but_binds_it(self):
        fp = sa.target_fingerprint(FAKE_ENV)
        self.assertRegex(fp, r"^[0-9a-f]{12}$")
        other = dict(FAKE_ENV, PGHOST="db.other.invalid")
        self.assertNotEqual(fp, sa.target_fingerprint(other))

    def test_script_source_has_no_secret_shapes(self):
        source = SCRIPT.read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"sbp_[A-Za-z0-9]{10,}", source))
        self.assertIsNone(re.search(r"eyJ[A-Za-z0-9_-]{20,}", source))
        self.assertNotIn(FAKE_ENV["PGPASSWORD"], source)


class IsolationAndRollbackSqlTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.isolation = (SUPABASE / "tests" / "rls_isolation.sql") \
            .read_text(encoding="utf-8")
        cls.rollback = (SUPABASE / "scripts" / "staging_rollback.sql") \
            .read_text(encoding="utf-8")

    def test_isolation_is_transactional_and_rolls_back(self):
        body = re.sub(r"--[^\n]*", "", self.isolation).lower()
        self.assertIn("begin;", body)
        self.assertTrue(body.rstrip().endswith("rollback;"))
        self.assertNotIn("commit;", body)

    def test_isolation_covers_user_separation(self):
        sql = self.isolation
        for needle in (
            "set local role authenticated",
            "set local role anon",
            "request.jwt.claim.sub",
            "accept_family_invite",
            "cannot inflate own points",
            "cannot see sibling progress",
            "guardian cannot see linked child ayah marks",
            "last guardian cannot remove own seat",
            "delete_my_account",
            "example.invalid",
        ):
            self.assertIn(needle, sql)
        # Only fake identities, no real-looking emails.
        emails = re.findall(r"[\w.+-]+@[\w-]+\.[\w.]+", sql)
        self.assertTrue(all(e.endswith("example.invalid")
                            for e in emails))

    def test_rollback_is_guarded_and_scoped(self):
        sql = self.rollback
        self.assertIn("isghaa.rollback_confirm", sql)
        self.assertIn("DROP ISGHAA STAGING", sql)
        self.assertIn("drop trigger if exists on_auth_user_created",
                      sql)
        for table in sa.EXPECTED_TABLES:
            self.assertIn(f"drop table if exists public.{table}", sql)
        self.assertIn("private.isghaa_migration_history", sql)
        body = re.sub(r"--[^\n]*", "", sql).lower()
        self.assertNotIn("cascade", body)  # no blanket cascade drops
        self.assertNotIn("truncate", body)
        self.assertNotIn("drop schema if exists public", body)
        self.assertNotIn("auth.users;", body.replace(
            "on auth.users;", ""))  # never drops the auth table


class DocsTest(unittest.TestCase):
    def test_staging_runbook_covers_gates_and_rollback(self):
        doc = (SUPABASE / "STAGING.md").read_text(encoding="utf-8")
        for needle in ("dry-run", "--check-db", "--apply",
                       "ISGHAA_TARGET_ENV=staging", "fingerprint",
                       "rls_isolation.sql", "staging_rollback.sql",
                       "مطبق على مشروع", "RLS-REAL-USERS.md", "PGPASSWORD"):
            self.assertIn(needle, doc)


if __name__ == "__main__":
    unittest.main()
