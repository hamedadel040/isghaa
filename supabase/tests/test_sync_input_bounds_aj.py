# SPDX-License-Identifier: AGPL-3.0-or-later
"""Static tests for migration 10 (sync input bounds).

Written and statically tested only: the migration is NOT applied
to any live project by this change; applying it is the project
owner's step, after which the real-user RLS script re-runs.
"""
from __future__ import annotations

import pathlib
import re
import unittest

SUPABASE = pathlib.Path(__file__).resolve().parents[1]
MIGRATION = (
    SUPABASE / "migrations" / "20261220233000_sync_input_bounds.sql"
)
SQL = MIGRATION.read_text(encoding="utf-8")
SQL_LOWER = SQL.lower()


def function_body(name: str) -> str:
    match = re.search(
        rf"create\s+or\s+replace\s+function\s+private\.{name}\(\)"
        r".*?as\s+\$\$(.*?)\$\$;",
        SQL,
        re.IGNORECASE | re.DOTALL,
    )
    assert match, name
    return match.group(1).lower()


class SyncInputBoundsTest(unittest.TestCase):
    def test_migration_declares_not_applied(self):
        self.assertIn("not\n-- applied to any live project", SQL_LOWER)

    def test_tombstone_guard_canonical_key_and_server_clock(self):
        body = function_body("guard_sync_tombstone")
        self.assertIn("auth.uid() is not null", body)
        self.assertNotIn("current_user", body)
        self.assertIn(
            "'^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}:(memorized|bookmark)$'",
            body,
        )
        self.assertIn("private.is_valid_ayah", body)
        self.assertIn("new.deleted_at := now()", body)
        self.assertIn(
            "create trigger sync_tombstones_guard\n"
            "  before insert or update on public.sync_tombstones",
            SQL_LOWER,
        )

    def test_tombstone_remediation_folds_and_drops(self):
        # Invalid keys deleted, leading-zero spellings folded onto
        # the canonical key keeping the newest deleted_at.
        self.assertIn("delete from public.sync_tombstones t", SQL_LOWER)
        self.assertIn("row_number() over", SQL_LOWER)
        self.assertIn("update public.sync_tombstones t", SQL_LOWER)

    def test_ayah_mark_insert_timestamps_are_server_facts(self):
        body = function_body("guard_ayah_mark_insert")
        self.assertIn("new.created_at := now()", body)
        self.assertIn("new.updated_at := now()", body)
        self.assertIn(
            "create trigger ayah_marks_guard_insert\n"
            "  before insert on public.ayah_marks",
            SQL_LOWER,
        )

    def test_stats_guard_future_day_and_row_cap(self):
        body = function_body("guard_stats_daily")
        self.assertIn("new.day > current_date + 2", body)
        self.assertIn("pg_advisory_xact_lock", body)
        self.assertIn(">= 5000", body)
        # An upsert of an existing row stays allowed at the cap.
        self.assertIn("not exists", body)
        self.assertIn(
            "create trigger stats_daily_guard\n"
            "  before insert or update on public.stats_daily",
            SQL_LOWER,
        )
        self.assertIn(
            "delete from public.stats_daily\nwhere day > current_date + 2",
            SQL_LOWER,
        )

    def test_invite_insert_guard_cleans_dead_and_caps_live(self):
        body = function_body("guard_invite_insert")
        # Migration 9 behaviour survives.
        self.assertIn("new.created_at := now()", body)
        self.assertIn("new.uses := 0", body)
        self.assertIn("pg_advisory_xact_lock", body)
        self.assertIn(
            "i.expires_at <= now() or i.uses >= i.max_uses", body)
        self.assertIn(">= 50", body)
        self.assertIn("family invite limit reached", body)

    def test_guards_are_definer_with_locked_down_execute(self):
        for name in (
            "guard_sync_tombstone",
            "guard_ayah_mark_insert",
            "guard_stats_daily",
            "guard_invite_insert",
        ):
            self.assertIn(
                f"revoke all on function private.{name}() from public",
                SQL_LOWER,
            )
            self.assertIn(
                f"revoke all on function private.{name}() from anon",
                SQL_LOWER,
            )
            self.assertIn(
                f"grant execute on function private.{name}()",
                SQL_LOWER,
            )
        self.assertEqual(SQL_LOWER.count("security definer"), 4)
        self.assertEqual(SQL_LOWER.count("set search_path = ''"), 4)


if __name__ == "__main__":
    unittest.main()
