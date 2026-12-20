#!/usr/bin/env python3
"""Safe staging apply/verify for the Isghaa Supabase migrations.

Default mode is a local dry-run: it validates the migration files and
prints the plan WITHOUT opening any database connection.

Modes (mutually exclusive):
  (default)     local preflight + plan only, no connection at all
  --check-db    read-only probes against the target + plan, no writes
  --verify      read-only structural/RLS assertions, no writes
  --apply       apply pending migrations, then verify (see gates below)

Apply gates — ALL required, checked before any connection is made:
  * environment variable ISGHAA_TARGET_ENV=staging
  * --confirm "APPLY ISGHAA STAGING" (exact phrase)
  * --confirm-target <fingerprint> matching the fingerprint printed by
    a previous --check-db run against the same target, so the operator
    confirms WHICH database, not just that they meant to apply
  * libpq environment (PGHOST/PGPORT/PGDATABASE/PGUSER, password via
    PGPASSWORD or ~/.pgpass). Connection values are passed to psql
    through its environment only — never argv, never printed, and
    psql output is redacted before it reaches the terminal/logs.

Idempotency / tracking: the migrations themselves are plain DDL and
are NOT re-runnable. This script records each applied migration
(version, name, SHA-256 of file) in private.isghaa_migration_history
inside the same transaction as the migration, under an advisory lock.
Re-runs apply only the pending suffix; checksum drift, unknown
applied versions, gaps, or pre-existing schema objects with no
history (e.g. someone applied via the SQL editor) all stop the run
instead of guessing. Do not mix this script with `supabase db push`
or manual SQL-editor applies on the same database: their histories
would diverge, and this script will refuse the result.

This script has never been run against a live Supabase project by its
authors. See supabase/STAGING.md for the runbook and rollback.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

CONFIRM_PHRASE = "APPLY ISGHAA STAGING"
HISTORY_TABLE = "private.isghaa_migration_history"
ADVISORY_LOCK_KEY = "isghaa-staging-migrations"

EXPECTED_TABLES = (
    "profiles", "families", "family_members", "member_progress",
    "ayah_marks", "reading_state", "sync_tombstones", "family_invites",
    "hifz_plan_state", "stats_daily", "family_progress_consents",
)

# Exact policy inventory from migrations 2+4+5: table:policy:CMD (24).
EXPECTED_POLICIES = (
    "ayah_marks:ayah_marks_all_own:ALL",
    "families:families_delete_guardian:DELETE",
    "families:families_select_member:SELECT",
    "families:families_update_guardian:UPDATE",
    "family_invites:family_invites_delete_guardian:DELETE",
    "family_invites:family_invites_insert_guardian:INSERT",
    "family_invites:family_invites_select_guardian:SELECT",
    "family_invites:family_invites_update_guardian:UPDATE",
    "family_members:family_members_delete:DELETE",
    "family_members:family_members_insert_guardian:INSERT",
    "family_members:family_members_select:SELECT",
    "family_members:family_members_update_guardian:UPDATE",
    "family_progress_consents:"
    "family_progress_consents_select:SELECT",
    "hifz_plan_state:hifz_plan_state_all_own:ALL",
    "member_progress:member_progress_delete:DELETE",
    "member_progress:member_progress_insert:INSERT",
    "member_progress:member_progress_select:SELECT",
    "member_progress:member_progress_update:UPDATE",
    "profiles:profiles_insert_own:INSERT",
    "profiles:profiles_select_own:SELECT",
    "profiles:profiles_update_own:UPDATE",
    "reading_state:reading_state_all_own:ALL",
    "stats_daily:stats_daily_all_own:ALL",
    "sync_tombstones:sync_tombstones_all_own:ALL",
)

# Exact authenticated table grants from migrations 2+4+5 (39 rows);
# consent rows are RPC-written, so authenticated holds SELECT only.
EXPECTED_GRANTS = tuple(sorted(
    [f"{t}:{p}" for t in EXPECTED_TABLES
     for p in ("SELECT", "INSERT", "UPDATE", "DELETE")
     if not (t == "profiles" and p == "DELETE")
     and not (t == "families" and p == "INSERT")
     and not (t == "family_progress_consents" and p != "SELECT")]
))

EXPECTED_PRIVATE_FUNCTIONS = (
    "is_valid_ayah", "set_updated_at", "is_family_guardian",
    "is_family_member", "can_view_member", "handle_new_user",
    "guard_family_member_insert", "guard_family_member_update",
    "guard_last_guardian_delete", "guard_member_progress",
    "guard_family_update", "guard_invite_update",
    "guard_invite_insert",
    "has_active_progress_consent", "guard_member_progress_consent",
    "purge_progress_on_consent_delete",
    "guard_member_seat_change",
    "guard_sync_tombstone", "guard_ayah_mark_insert",
    "guard_stats_daily",
    "clean_display_name", "guard_family_name",
    "guard_member_display_name", "guard_profile_display_name",
)

EXPECTED_TRIGGERS = (
    "profiles_set_updated_at", "families_set_updated_at",
    "family_members_set_updated_at", "member_progress_set_updated_at",
    "ayah_marks_set_updated_at", "reading_state_set_updated_at",
    "hifz_plan_state_set_updated_at", "stats_daily_set_updated_at",
    "on_auth_user_created", "family_members_guard_insert",
    "family_members_guard_update", "family_members_guard_last_guardian",
    "member_progress_guard", "families_guard_update",
    "family_invites_guard_update", "family_invites_guard_insert",
    "family_progress_consents_set_updated_at",
    "family_progress_consents_purge_progress",
    "member_progress_consent_guard",
    "family_members_seat_change_guard",
    "sync_tombstones_guard", "ayah_marks_guard_insert",
    "stats_daily_guard",
    "families_name_guard", "family_members_name_guard",
    "profiles_name_guard",
)

EXPECTED_RPCS = ("create_family", "accept_family_invite",
                 "delete_my_account", "grant_progress_consent",
                 "confirm_progress_consent",
                 "revoke_progress_consent")

FILENAME_RE = re.compile(r"^(\d{14})_([a-z0-9_]+)\.sql$")
SECRET_RES = (
    re.compile(r"sbp_[A-Za-z0-9]{10,}"),
    re.compile(r"eyJ[A-Za-z0-9_-]{20,}"),
    re.compile(r"postgres(?:ql)?://[^\s/]+:[^@\s]+@"),
    re.compile(r"BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY"),
)
TXN_CONTROL_RE = re.compile(
    r"^\s*(begin|commit|rollback|start\s+transaction)\s*;",
    re.IGNORECASE | re.MULTILINE,
)
PSQL_META_RE = re.compile(r"^\s*\\[a-zA-Z]", re.MULTILINE)
LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1"}


class StagingError(Exception):
    """Operator-facing refusal/failure; message must stay secret-free."""


@dataclass(frozen=True)
class Migration:
    version: str
    name: str
    path: Path
    sha256: str
    sql: str


def default_migrations_dir() -> Path:
    return Path(__file__).resolve().parent.parent / "migrations"


def load_migrations(migrations_dir: Path) -> list[Migration]:
    """Local preflight: naming, order, content safety. No DB access."""
    if not migrations_dir.is_dir():
        raise StagingError(f"migrations dir not found: {migrations_dir}")
    files = sorted(migrations_dir.glob("*.sql"))
    if not files:
        raise StagingError(f"no .sql migrations in {migrations_dir}")
    migrations: list[Migration] = []
    seen_versions: set[str] = set()
    previous = ""
    for path in files:
        match = FILENAME_RE.match(path.name)
        if not match:
            raise StagingError(
                f"bad migration filename (want "
                f"YYYYMMDDHHMMSS_name.sql): {path.name}")
        version, name = match.groups()
        if version in seen_versions:
            raise StagingError(f"duplicate migration version: {version}")
        if version <= previous:
            raise StagingError("migration versions are not increasing")
        seen_versions.add(version)
        previous = version
        raw = path.read_bytes()
        if not raw.strip():
            raise StagingError(f"empty migration file: {path.name}")
        try:
            sql = raw.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise StagingError(f"migration is not UTF-8: {path.name}") from exc
        for pattern in SECRET_RES:
            if pattern.search(sql):
                raise StagingError(
                    f"possible secret shape in {path.name}; refusing")
        if TXN_CONTROL_RE.search(sql):
            raise StagingError(
                f"{path.name} contains transaction control; this "
                "script wraps each migration in its own transaction")
        if PSQL_META_RE.search(sql):
            raise StagingError(
                f"{path.name} contains a psql meta-command; refusing")
        migrations.append(Migration(
            version=version, name=name, path=path,
            sha256=hashlib.sha256(raw).hexdigest(), sql=sql))
    return migrations


def plan(migrations: list[Migration],
         applied: dict[str, tuple[str, str]]) -> list[Migration]:
    """Pending suffix, or refuse on drift/unknown/gap.

    `applied` maps version -> (name, sha256) from the history table.
    Applied migrations must be an exact prefix of the local list with
    identical name and checksum; anything else means the database and
    the repo disagree and a human must reconcile them first.
    """
    local = {m.version: m for m in migrations}
    for version, (name, sha) in sorted(applied.items()):
        if version not in local:
            raise StagingError(
                f"database has applied migration {version} ({name}) "
                "that is not in this repo; refusing to guess")
        if local[version].name != name:
            raise StagingError(
                f"migration {version} name drift: database has "
                f"'{name}', repo has '{local[version].name}'")
        if local[version].sha256 != sha:
            raise StagingError(
                f"migration {version} ({name}) checksum drift: the "
                "file changed after it was applied; never edit an "
                "applied migration — add a new one")
    pending: list[Migration] = []
    gap_seen = False
    for migration in migrations:
        if migration.version in applied:
            if gap_seen:
                raise StagingError(
                    "applied migrations are not a prefix of the repo "
                    f"list (gap before {migration.version}); a human "
                    "must reconcile the history first")
        else:
            gap_seen = True
            pending.append(migration)
    return pending


def target_fingerprint(env: dict[str, str]) -> str:
    """Short non-secret identifier of the target, for confirmation."""
    material = "|".join((
        env.get("PGHOST", ""), env.get("PGPORT") or "5432",
        env.get("PGDATABASE", ""), env.get("PGUSER", "")))
    return hashlib.sha256(material.encode("utf-8")).hexdigest()[:12]


def redact(text: str, env: dict[str, str]) -> str:
    """Strip connection values from anything psql prints."""
    for key in ("PGPASSWORD", "PGHOST", "PGUSER", "PGDATABASE"):
        value = env.get(key, "")
        if value:
            text = text.replace(value, f"<{key.lower()}-redacted>")
    return text


def psql_env(env: dict[str, str]) -> dict[str, str]:
    child = dict(env)
    child.setdefault("PGAPPNAME", "isghaa-staging-apply")
    # Remote targets must use TLS unless the operator explicitly set
    # PGSSLMODE themselves (their choice, documented in STAGING.md).
    if "PGSSLMODE" not in child and \
            child.get("PGHOST", "") not in LOCAL_HOSTS:
        child["PGSSLMODE"] = "require"
    return child


def psql_argv() -> list[str]:
    # No host/user/password here: libpq reads them from the child
    # environment, so they never appear in the process list.
    return ["psql", "-X", "-q", "-v", "ON_ERROR_STOP=1",
            "-A", "-t", "-F", "\t"]


def run_psql(argv, env, sql):
    proc = subprocess.run(
        argv, env=env, input=sql, capture_output=True, text=True,
        timeout=300, check=False)
    return proc.returncode, proc.stdout, proc.stderr


def execute(runner, env, sql, what):
    rc, out, err = runner(psql_argv(), psql_env(env), sql)
    if rc != 0:
        detail = redact((err or out).strip(), env)
        raise StagingError(f"{what} failed (psql exit {rc}): {detail}")
    return out


PROBE_SQL = f"""-- isghaa_probe (read-only)
select 'server_version', current_setting('server_version')
union all select 'roles_ok', (
  select (count(*) = 3)::text from pg_roles
  where rolname in ('anon', 'authenticated', 'service_role'))
union all select 'auth_users', (
  select exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'auth' and c.relname = 'users')::text)
union all select 'auth_uid_fn', (
  select exists (
    select 1 from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'auth' and p.proname = 'uid')::text)
union all select 'history_exists', (
  select (to_regclass('{HISTORY_TABLE}') is not null)::text)
union all select 'existing_tables', (
  select count(*)::text from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r'
    and c.relname in ({", ".join(repr(t) for t in EXPECTED_TABLES)}))
union all select 'existing_policies', (
  select count(*)::text from pg_policies
  where schemaname = 'public'
    and tablename in ({", ".join(repr(t) for t in EXPECTED_TABLES)}))
union all select 'can_create_public',
  has_schema_privilege(current_user, 'public', 'CREATE')::text
union all select 'can_trigger_auth', (
  select coalesce(bool_or(
    has_table_privilege(current_user, c.oid, 'TRIGGER')), false)::text
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'auth' and c.relname = 'users');
"""

HISTORY_SQL = f"""-- isghaa_history (read-only)
select version, name, sha256 from {HISTORY_TABLE} order by version;
"""

BOOTSTRAP_SQL = f"""-- isghaa_bootstrap
begin;
set local lock_timeout = '10s';
set local statement_timeout = '120s';
select pg_advisory_xact_lock(
  hashtextextended('{ADVISORY_LOCK_KEY}', 0));
create schema if not exists private;
revoke all on schema private from public;
revoke all on schema private from anon;
create table if not exists {HISTORY_TABLE} (
  version text primary key check (version ~ '^[0-9]{{14}}$'),
  name text not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{{64}}$'),
  applied_at timestamptz not null default now(),
  applied_by text not null default current_user
);
revoke all on {HISTORY_TABLE} from public, anon, authenticated;
alter table {HISTORY_TABLE} enable row level security;
commit;
"""


def apply_sql(migration: Migration) -> str:
    # version/name/sha256 are regex-validated in load_migrations, so
    # interpolating them as literals cannot break out of the quotes.
    return f"""-- isghaa_apply:{migration.version}
begin;
set local lock_timeout = '10s';
set local statement_timeout = '120s';
select pg_advisory_xact_lock(
  hashtextextended('{ADVISORY_LOCK_KEY}', 0));
do $guard$
begin
  if exists (select 1 from {HISTORY_TABLE}
             where version = '{migration.version}') then
    raise exception 'migration {migration.version} already applied';
  end if;
end
$guard$;
{migration.sql}
insert into {HISTORY_TABLE} (version, name, sha256)
values ('{migration.version}', '{migration.name}',
        '{migration.sha256}');
commit;
"""


def _sql_text_array(values) -> str:
    return "array[" + ", ".join(repr(v) for v in values) + "]"


def verify_sql() -> str:
    tables = ", ".join(repr(t) for t in EXPECTED_TABLES)
    return f"""-- isghaa_verify (read-only)
select 'tables_present',
  (select count(*) from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'
     and c.relname in ({tables})) = {len(EXPECTED_TABLES)},
  (select count(*)::text from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'
     and c.relname in ({tables})) || '/{len(EXPECTED_TABLES)} tables'
union all select 'rls_enabled_all',
  (select count(*) from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity
     and c.relname in ({tables})) = {len(EXPECTED_TABLES)},
  'rls on every expected table'
union all select 'policies_exact',
  coalesce((select array_agg(
      tablename || ':' || policyname || ':' || cmd
      order by tablename || ':' || policyname || ':' || cmd)
    from pg_policies
    where schemaname = 'public' and tablename in ({tables})),
    array[]::text[]) = {_sql_text_array(EXPECTED_POLICIES)},
  (select count(*)::text from pg_policies
   where schemaname = 'public' and tablename in ({tables}))
    || '/{len(EXPECTED_POLICIES)} policies'
union all select 'policies_authenticated_only',
  (select count(*) from pg_policies
   where schemaname = 'public' and tablename in ({tables})
     and roles <> array['authenticated']::name[]) = 0,
  'no anon/public policy roles'
union all select 'no_permissive_policies',
  (select count(*) from pg_policies
   where schemaname = 'public' and tablename in ({tables})
     and (qual in ('true', '(true)')
          or with_check in ('true', '(true)'))) = 0,
  'no USING/WITH CHECK (true)'
union all select 'anon_no_table_grants',
  (select count(*) from information_schema.role_table_grants
   where table_schema = 'public' and grantee = 'anon'
     and table_name in ({tables})) = 0,
  'anon holds no table privileges'
union all select 'authenticated_grants_exact',
  coalesce((select array_agg(
      table_name || ':' || privilege_type
      order by table_name || ':' || privilege_type)
    from information_schema.role_table_grants
    where table_schema = 'public' and grantee = 'authenticated'
      and table_name in ({tables})), array[]::text[])
    = {_sql_text_array(EXPECTED_GRANTS)},
  'grant matrix matches migration 2'
union all select 'rpcs_hardened',
  (select count(*) from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ({", ".join(repr(r) for r in EXPECTED_RPCS)})
     and p.prosecdef
     and 'search_path=' = any (coalesce(p.proconfig, array[]::text[])))
    = {len(EXPECTED_RPCS)},
  'security definer + empty search_path'
union all select 'anon_cannot_execute_rpcs',
  not coalesce((select bool_or(
      has_function_privilege('anon', p.oid, 'execute'))
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ({", ".join(repr(r) for r in EXPECTED_RPCS)})),
    true),
  'anon execute denied on all RPCs'
union all select 'private_helpers_present',
  (select count(distinct p.proname) from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private'
     and p.proname in ({", ".join(
         repr(f) for f in EXPECTED_PRIVATE_FUNCTIONS)}))
    = {len(EXPECTED_PRIVATE_FUNCTIONS)},
  '{len(EXPECTED_PRIVATE_FUNCTIONS)} private functions'
union all select 'private_schema_closed_to_anon',
  case when exists (select 1 from pg_namespace
                    where nspname = 'private')
       then not has_schema_privilege('anon', 'private', 'USAGE')
       else false end,
  'anon has no USAGE on private'
union all select 'triggers_present',
  (select count(distinct tgname) from pg_trigger
   where not tgisinternal
     and tgname in ({", ".join(repr(t) for t in EXPECTED_TRIGGERS)}))
    = {len(EXPECTED_TRIGGERS)},
  '{len(EXPECTED_TRIGGERS)} guard/updated_at triggers'
union all select 'auth_signup_trigger',
  exists (select 1 from pg_trigger t
          join pg_class c on c.oid = t.tgrelid
          join pg_namespace n on n.oid = c.relnamespace
          where t.tgname = 'on_auth_user_created'
            and n.nspname = 'auth' and c.relname = 'users'
            and not t.tgisinternal),
  'profile auto-create on auth.users'
union all select 'fk_delete_rules',
  (select count(*) from information_schema.table_constraints tc
   join information_schema.referential_constraints rc
     on rc.constraint_name = tc.constraint_name
    and rc.constraint_schema = tc.constraint_schema
   where tc.constraint_type = 'FOREIGN KEY'
     and tc.table_schema = 'public'
     and tc.table_name in ({tables})
     and rc.delete_rule = 'SET NULL') = 2
  and (select count(*) from information_schema.table_constraints tc
   join information_schema.referential_constraints rc
     on rc.constraint_name = tc.constraint_name
    and rc.constraint_schema = tc.constraint_schema
   where tc.constraint_type = 'FOREIGN KEY'
     and tc.table_schema = 'public'
     and tc.table_name in ({tables})
     and rc.delete_rule not in ('CASCADE', 'SET NULL')) = 0,
  'cascade everywhere except the two documented SET NULL links';
"""


def parse_probe(out: str) -> dict[str, str]:
    probe = {}
    for line in out.splitlines():
        if "\t" in line:
            key, value = line.split("\t", 1)
            probe[key.strip()] = value.strip()
    return probe


def parse_history(out: str) -> dict[str, tuple[str, str]]:
    applied = {}
    for line in out.splitlines():
        parts = line.strip().split("\t")
        if len(parts) == 3:
            applied[parts[0]] = (parts[1], parts[2])
    return applied


def parse_verify(out: str) -> list[tuple[str, bool, str]]:
    checks = []
    for line in out.splitlines():
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 2:
            checks.append((parts[0], parts[1] in ("t", "true"),
                           parts[2] if len(parts) > 2 else ""))
    return checks


def probe_target(runner, env) -> tuple[dict[str, str],
                                         dict[str, tuple[str, str]]]:
    probe = parse_probe(execute(runner, env, PROBE_SQL, "probe"))
    if not probe:
        raise StagingError("probe returned nothing; is psql able to "
                           "connect with the PG* environment?")
    applied: dict[str, tuple[str, str]] = {}
    if probe.get("history_exists") == "true":
        applied = parse_history(
            execute(runner, env, HISTORY_SQL, "history read"))
    return probe, applied


def check_probe(probe: dict[str, str],
                applied: dict[str, tuple[str, str]]) -> None:
    """Refuse targets that cannot or must not receive the schema."""
    if probe.get("roles_ok") != "true":
        raise StagingError(
            "roles anon/authenticated/service_role not all present; "
            "this does not look like a Supabase database")
    if probe.get("auth_users") != "true" or \
            probe.get("auth_uid_fn") != "true":
        raise StagingError(
            "auth.users / auth.uid() missing; migrations depend on "
            "the Supabase auth schema")
    if probe.get("can_create_public") != "true":
        raise StagingError(
            "connecting role cannot CREATE in schema public")
    if probe.get("can_trigger_auth") != "true":
        raise StagingError(
            "connecting role cannot create the signup trigger on "
            "auth.users (owner-level access required)")
    if not applied and (
            int(probe.get("existing_tables", "0")) > 0
            or int(probe.get("existing_policies", "0")) > 0):
        raise StagingError(
            "expected tables/policies already exist but the migration "
            "history is empty — the schema was applied by another "
            "route (SQL editor / supabase db push?) or partially. "
            "Refusing to guess; reconcile manually (see STAGING.md)")


def print_plan(migrations, pending, out) -> None:
    pending_versions = {m.version for m in pending}
    for m in migrations:
        state = "PENDING" if m.version in pending_versions else "applied"
        print(f"  [{state}] {m.version}_{m.name}.sql "
              f"sha256:{m.sha256[:12]}", file=out)


def require_connection_env(env: dict[str, str]) -> None:
    missing = [k for k in ("PGHOST", "PGDATABASE", "PGUSER")
               if not env.get(k)]
    if missing:
        raise StagingError(
            "missing connection environment: " + ", ".join(missing)
            + " (set PG* variables; password via PGPASSWORD or "
              "~/.pgpass — never on the command line)")


def run_verify(runner, env, migrations, out) -> bool:
    probe, applied = probe_target(runner, env)
    checks = parse_verify(
        execute(runner, env, verify_sql(), "verify"))
    if not checks:
        raise StagingError("verify returned no checks")
    try:
        pending = plan(migrations, applied)
        history_ok = not pending
        history_detail = ("history matches repo checksums"
                          if history_ok else
                          f"{len(pending)} migration(s) still pending")
    except StagingError as exc:
        history_ok, history_detail = False, str(exc)
    if probe.get("history_exists") != "true":
        history_ok, history_detail = False, "history table missing"
    checks.append(("history_matches_repo", history_ok, history_detail))
    all_ok = True
    for name, ok, detail in checks:
        print(f"  [{'PASS' if ok else 'FAIL'}] {name}: {detail}",
              file=out)
        all_ok = all_ok and ok
    return all_ok


def main(argv=None, env=None, runner=run_psql, out=None) -> int:
    env = dict(os.environ if env is None else env)
    out = sys.stdout if out is None else out
    parser = argparse.ArgumentParser(
        description="Isghaa Supabase staging migrations "
                    "(dry-run by default; see supabase/STAGING.md)")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-db", action="store_true",
                      help="read-only probes + plan, no writes")
    mode.add_argument("--verify", action="store_true",
                      help="read-only structural/RLS assertions")
    mode.add_argument("--apply", action="store_true",
                      help="apply pending migrations, then verify")
    parser.add_argument("--confirm", default="",
                        help=f'exact phrase required with --apply: '
                             f'"{CONFIRM_PHRASE}"')
    parser.add_argument("--confirm-target", default="",
                        help="target fingerprint from --check-db, "
                             "required with --apply")
    parser.add_argument("--migrations-dir", type=Path,
                        default=default_migrations_dir())
    args = parser.parse_args(argv)

    try:
        migrations = load_migrations(args.migrations_dir)
        print(f"preflight ok: {len(migrations)} migration(s), "
              "ordered, no secrets/txn-control/meta-commands",
              file=out)

        if not (args.check_db or args.verify or args.apply):
            print("DRY-RUN (default): no database connection made. "
                  "Plan if applied to an empty staging database:",
                  file=out)
            print_plan(migrations, migrations, out)
            print("next: set PG* env + ISGHAA_TARGET_ENV=staging, "
                  "run --check-db, then --apply with the printed "
                  "fingerprint. See supabase/STAGING.md", file=out)
            return 0

        require_connection_env(env)
        fingerprint = target_fingerprint(env)

        if args.apply:
            # All gates are checked before any connection is made.
            if env.get("ISGHAA_TARGET_ENV") != "staging":
                raise StagingError(
                    "refusing --apply: ISGHAA_TARGET_ENV must be "
                    "exactly 'staging'")
            if args.confirm != CONFIRM_PHRASE:
                raise StagingError(
                    f'refusing --apply: pass --confirm '
                    f'"{CONFIRM_PHRASE}"')
            if args.confirm_target != fingerprint:
                raise StagingError(
                    "refusing --apply: --confirm-target does not "
                    "match this target's fingerprint; run --check-db "
                    "against the intended staging database first")

        probe, applied = probe_target(runner, env)
        print(f"target fingerprint: {fingerprint} "
              f"(postgres {probe.get('server_version', '?')})",
              file=out)

        if args.verify:
            # Verify reports bad states as FAIL lines instead of
            # refusing, so a manually-applied or drifted database
            # can still be inspected read-only.
            print("verify (read-only):", file=out)
            return 0 if run_verify(runner, env, migrations, out) else 1

        check_probe(probe, applied)
        pending = plan(migrations, applied)

        if args.check_db:
            print("check-db (read-only): plan:", file=out)
            print_plan(migrations, pending, out)
            print(f"to apply: --apply --confirm \"{CONFIRM_PHRASE}\" "
                  f"--confirm-target {fingerprint} "
                  "(with ISGHAA_TARGET_ENV=staging)", file=out)
            return 0

        # --apply
        if not pending:
            print("nothing to apply: history already matches the "
                  "repo; verifying instead of re-running DDL",
                  file=out)
        else:
            if probe.get("history_exists") != "true":
                execute(runner, env, BOOTSTRAP_SQL, "history bootstrap")
                print("history table ready "
                      f"({HISTORY_TABLE}, RLS on, no API grants)",
                      file=out)
            for migration in pending:
                execute(runner, env, apply_sql(migration),
                        f"apply {migration.version}_{migration.name}")
                print(f"applied {migration.version}_{migration.name} "
                      f"sha256:{migration.sha256[:12]}", file=out)
        print("post-apply verify:", file=out)
        if not run_verify(runner, env, migrations, out):
            print("APPLIED BUT VERIFY FAILED — do not use this "
                  "database; see STAGING.md rollback", file=out)
            return 1
        print("staging apply + verify ok. Next: run the RLS "
              "isolation SQL (supabase/tests/rls_isolation.sql) "
              "before calling staging ready.", file=out)
        return 0
    except StagingError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
