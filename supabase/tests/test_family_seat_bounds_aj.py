# SPDX-License-Identifier: AGPL-3.0-or-later
"""Static tests for migration 11 (family seat bounds).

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
    SUPABASE / "migrations" / "20261220235500_family_seat_bounds.sql"
)
SQL = MIGRATION.read_text(encoding="utf-8")
SQL_LOWER = SQL.lower()
FAMILY_SYNC = (
    SUPABASE.parent / "app" / "lib" / "family_sync.dart"
).read_text(encoding="utf-8")


def function_body(name: str) -> str:
    match = re.search(
        rf"create\s+or\s+replace\s+function\s+private\.{name}\(\)"
        r".*?as\s+\$\$(.*?)\$\$;",
        SQL,
        re.IGNORECASE | re.DOTALL,
    )
    assert match, name
    return match.group(1).lower()


class FamilySeatBoundsTest(unittest.TestCase):
    def test_migration_declares_not_applied(self):
        self.assertIn("not\n-- applied to any live project", SQL_LOWER)
        # Over-cap seats are never deleted by the migration.
        self.assertNotIn("delete from public.family_members", SQL_LOWER)

    def test_seat_insert_caps_guardian_and_linked_seats(self):
        body = function_body("guard_family_member_insert")
        # Per-family cap from migration 3 survives.
        self.assertIn("family member limit reached", body)
        # Account caps, serialized per profile (lock seed 4).
        self.assertIn("hashtextextended(new.profile_id::text, 4)", body)
        self.assertIn("m.role = 'guardian'", body)
        self.assertIn(">= 10", body)
        self.assertIn("guardian family limit reached", body)
        self.assertIn(">= 50", body)
        self.assertIn("linked seat limit reached", body)
        # Client maps 'limit reached' to its limitReached kind.
        self.assertIn("kFamilyMaxLinkedSeats = 50", FAMILY_SYNC)
        # Insert timestamps are server facts on API writes.
        self.assertIn("auth.uid() is not null", body)
        self.assertIn("new.created_at := now()", body)
        self.assertNotIn("current_user", body)

    def test_promotion_checks_guardian_cap(self):
        body = function_body("guard_family_member_update")
        self.assertIn(
            "old.role = 'child' and new.role = 'guardian'", body)
        self.assertIn("hashtextextended(new.profile_id::text, 4)", body)
        self.assertIn("guardian family limit reached", body)
        # Migration 9 behaviour survives.
        self.assertIn("linking an account requires an invite", body)
        self.assertIn("cannot demote the last guardian", body)
        self.assertIn(
            "family member creation time cannot change", body)

    def test_family_creation_time_immutable_via_api(self):
        body = function_body("guard_family_update")
        self.assertIn("auth.uid() is not null", body)
        self.assertIn("new.created_by is distinct from old.created_by",
                      body)
        self.assertIn("new.created_at is distinct from old.created_at",
                      body)
        self.assertIn("family creation time cannot change", body)
        self.assertNotIn("current_user", body)

    def test_progress_timestamps_cannot_poison_snapshot(self):
        body = function_body("guard_member_progress")
        self.assertIn("auth.uid() is not null", body)
        self.assertIn("new.updated_at := now()", body)
        self.assertIn("interval '5 minutes'", body)
        self.assertIn("new.client_updated_at := now()", body)
        # Migration 9 behaviour survives.
        self.assertIn(
            "points and wird target are set by a guardian", body)
        self.assertIn("new.updated_by := auth.uid()", body)
        # Remediation resets out-of-range rows at apply time.
        self.assertIn("update public.member_progress", SQL_LOWER)
        self.assertIn("update public.families", SQL_LOWER)

    def test_client_invite_fetch_chunk_fits_row_cap(self):
        # 10 families x 50 invites = the 500-row fetch cap, so a
        # pre-cap guardian in >10 families still loads.
        self.assertIn(
            "size: _maxInviteRows ~/ kFamilyMaxMembersPerFamily",
            FAMILY_SYNC,
        )

    def test_guards_are_definer_with_locked_down_execute(self):
        flat = re.sub(r"\s+", " ", SQL_LOWER)
        for name in (
            "guard_family_member_insert",
            "guard_family_member_update",
            "guard_family_update",
            "guard_member_progress",
        ):
            self.assertIn(
                f"revoke all on function private.{name}() from public",
                flat,
            )
            self.assertIn(
                f"revoke all on function private.{name}() from anon",
                flat,
            )
            self.assertIn(
                f"grant execute on function private.{name}()",
                flat,
            )
        self.assertEqual(SQL_LOWER.count("security definer"), 4)
        self.assertEqual(SQL_LOWER.count("set search_path = ''"), 4)


if __name__ == "__main__":
    unittest.main()
