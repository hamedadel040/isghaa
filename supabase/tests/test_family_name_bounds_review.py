# SPDX-License-Identifier: AGPL-3.0-or-later
"""Static tests for migration 12 (family/profile name bounds).

Written and statically tested only: the migration is NOT applied
to any live project by this change; applying it is the project
owner's step, after which the real-user RLS script re-runs.

The hole: name CHECKs measured only btrim(name), so a raw name
padded with unbounded spaces — or made only of bidi/control or
unicode-space characters — passed the server and then failed
the client's strict snapshot parse for every family member,
with no in-app recovery.
"""
from __future__ import annotations

import pathlib
import re
import unittest

SUPABASE = pathlib.Path(__file__).resolve().parents[1]
MIGRATION = (
    SUPABASE / "migrations" / "20261221010000_family_name_bounds.sql"
)
SQL = MIGRATION.read_text(encoding="utf-8")
SQL_LOWER = SQL.lower()
FAMILY_SYNC = (
    SUPABASE.parent / "app" / "lib" / "family_sync.dart"
).read_text(encoding="utf-8")


def function_body(name: str) -> str:
    match = re.search(
        rf"create\s+or\s+replace\s+function\s+private\.{name}\("
        r"[^)]*\)\s*returns\s+\w+.*?as\s+\$\$(.*?)\$\$;",
        SQL,
        re.IGNORECASE | re.DOTALL,
    )
    assert match, name
    return match.group(1).lower()


class FamilyNameBoundsTest(unittest.TestCase):
    def test_migration_declares_not_applied(self):
        self.assertIn("not\n-- applied to any live project", SQL_LOWER)
        # Remediation renames poisoned rows; it never deletes
        # seats, consent, or progress.
        self.assertNotIn("delete from", SQL_LOWER)

    def test_clean_function_mirrors_client_sanitize(self):
        body = function_body("clean_display_name")
        # Control/bidi/format ranges as exact code points:
        # U+0001..U+001F, U+007F, U+061C, U+200E/U+200F,
        # U+202A..U+202E, U+2066..U+2069, U+FEFF.
        for needle in (
            "chr(1)", "chr(31)", "chr(127)", "chr(1564)",
            "chr(8206)", "chr(8207)", "chr(8234)", "chr(8238)",
            "chr(8294)", "chr(8297)", "chr(65279)",
        ):
            self.assertIn(needle, body)
        # Unicode spaces the client trim() removes: U+00A0,
        # U+1680, U+2000..U+200A, U+202F, U+205F, U+3000.
        for needle in (
            "chr(160)", "chr(5760)", "chr(8192)", "chr(8202)",
            "chr(8239)", "chr(8287)", "chr(12288)",
        ):
            self.assertIn(needle, body)
        self.assertIn("regexp_replace", body)
        self.assertIn("btrim", body)
        # The client side of the contract this mirrors.
        self.assertIn("sanitizeServerName", FAMILY_SYNC)
        self.assertIn("value.length > maxLength * 2", FAMILY_SYNC)

    def test_remediation_cleans_existing_names(self):
        for table, column, cap, fallback in (
            ("families", "name", 60, "عائلة"),
            ("family_members", "display_name", 40, "عضو"),
            ("profiles", "display_name", 40, "مستخدم إصغاء"),
        ):
            self.assertIn(f"update public.{table}", SQL_LOWER)
            self.assertIn(
                f"left(private.clean_display_name({column}), {cap})",
                SQL_LOWER,
            )
            self.assertIn(fallback, SQL)

    def test_guard_triggers_normalize_on_write(self):
        for func, table, column, cap in (
            ("guard_family_name", "families", "name", 60),
            ("guard_member_display_name", "family_members",
             "display_name", 40),
            ("guard_profile_display_name", "profiles",
             "display_name", 40),
        ):
            body = function_body(func)
            self.assertIn(f"new.{column}", body)
            self.assertIn("clean_display_name", body)
            self.assertIn(f", {cap})", body)
            self.assertIn(
                f"before insert or update on public.{table}",
                SQL_LOWER,
            )
        # Family/member names with no visible content are refused;
        # a profile insert (signup metadata) falls back instead of
        # failing account creation.
        self.assertIn(
            "family name has no visible content", SQL_LOWER)
        self.assertIn(
            "member display name has no visible content", SQL_LOWER)
        profile_body = function_body("guard_profile_display_name")
        self.assertIn("tg_op = 'insert'", profile_body)
        self.assertIn("مستخدم إصغاء", SQL)

    def test_raw_length_check_constraints_are_backstop(self):
        for constraint, column, cap in (
            ("families_name_raw_bounded", "name", 60),
            ("family_members_display_name_raw_bounded",
             "display_name", 40),
            ("profiles_display_name_raw_bounded", "display_name", 40),
        ):
            self.assertIn(f"add constraint {constraint}", SQL_LOWER)
            self.assertIn(
                f"char_length({column}) between 1 and {cap}",
                SQL_LOWER,
            )
        self.assertEqual(
            SQL_LOWER.count("private.clean_display_name("), 17)
        self.assertIn(
            "clean_display_name(name) <> ''", SQL_LOWER)
        self.assertIn(
            "clean_display_name(display_name) <> ''", SQL_LOWER)

    def test_migration_12_precedes_13(self):
        # Migration 13 (invisible-format name chars) extends
        # 12's clean_display_name and applies after it.
        migrations = sorted(
            (SUPABASE / "migrations").glob("*.sql"))
        self.assertEqual(
            migrations[-1].name,
            "20261221020000_family_invisible_name_chars.sql")
        self.assertEqual(migrations[-2].name, MIGRATION.name)
        self.assertEqual(len(migrations), 13)


if __name__ == "__main__":
    unittest.main()
