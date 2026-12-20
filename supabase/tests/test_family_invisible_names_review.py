# SPDX-License-Identifier: AGPL-3.0-or-later
"""Static tests for migration 13 (invisible-format name chars).

Written and statically tested only: the migration is NOT applied
to any live project by this change; applying it is the project
owner's step, after migrations 10, 11 and 12, after which the
real-user RLS script re-runs. Child progress sharing stays
fail-closed until that script passes.

The hole: migration 12's clean_display_name strips control/bidi
characters and unicode spaces, but not invisible format
characters (zero-width space U+200B, word joiner U+2060,
variation selectors, tag characters, braille blank...). A
direct PostgREST write could store a name made only of those;
once the client strips them (same review), its strict snapshot
parser sees an empty name and rejects the whole family snapshot
for every member — the poisoning class migration 12 closed,
through the remaining character families. ZWNJ/ZWJ
(U+200C/U+200D) must NOT be stripped: legitimate orthography
in Arabic-script names.
"""
from __future__ import annotations

import pathlib
import re
import unittest

SUPABASE = pathlib.Path(__file__).resolve().parents[1]
MIGRATION = (
    SUPABASE / "migrations"
    / "20261221020000_family_invisible_name_chars.sql"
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


class FamilyInvisibleNamesTest(unittest.TestCase):
    def test_migration_declares_not_applied_and_order(self):
        self.assertIn("not\n-- applied to any live project", SQL_LOWER)
        self.assertIn("after migrations 10, 11 and 12", SQL_LOWER)
        # Remediation renames poisoned rows; it never deletes
        # seats, consent, or progress.
        self.assertNotIn("delete from", SQL_LOWER)

    def test_clean_function_strips_invisible_format_chars(self):
        body = function_body("clean_display_name")
        # Exact code points: U+00AD, U+034F, U+115F, U+1160,
        # U+17B4..U+17B5, U+180B..U+180F, U+200B, U+2060..U+2064,
        # U+2800, U+3164, U+FE00..U+FE0F, U+FFA0, U+FFF0..U+FFFB,
        # U+1BCA0..U+1BCA3, U+1D173..U+1D17A, U+E0001,
        # U+E0020..U+E007F.
        for needle in (
            "chr(173)", "chr(847)", "chr(4447)", "chr(4448)",
            "chr(6068)", "chr(6069)", "chr(6155)", "chr(6159)",
            "chr(8203)", "chr(8288)", "chr(8292)", "chr(10240)",
            "chr(12644)", "chr(65024)", "chr(65039)", "chr(65440)",
            "chr(65520)", "chr(65531)", "chr(113824)", "chr(113827)",
            "chr(118995)", "chr(119002)", "chr(917505)",
            "chr(917536)", "chr(917631)",
        ):
            self.assertIn(needle, body)
        # Migration 12's classes survive the replacement:
        # control/bidi and unicode spaces.
        for needle in (
            "chr(1)", "chr(31)", "chr(127)", "chr(1564)",
            "chr(8206)", "chr(8207)", "chr(8234)", "chr(8238)",
            "chr(8294)", "chr(8297)", "chr(65279)", "chr(160)",
            "chr(5760)", "chr(8192)", "chr(8202)", "chr(8239)",
            "chr(8287)", "chr(12288)",
        ):
            self.assertIn(needle, body)
        # ZWNJ/ZWJ are never in the strip class.
        self.assertNotIn("chr(8204)", body)
        self.assertNotIn("chr(8205)", body)
        # The client side of the contract this mirrors.
        self.assertIn("sanitizeServerName", FAMILY_SYNC)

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


if __name__ == "__main__":
    unittest.main()
