#!/usr/bin/env python3
"""Unit tests for tools/audit_size.py pack accounting (stdlib only).

Synthetic roots only: a tiny pubspec + assets + a two-pack catalog in
the exact Dart shape, so parsing, matching, projection, and mismatch
detection are covered without hashing the real ~27MB catalog.
Run: python3 -m unittest discover -s tools -p 'test_audit_size.py'
(from app/), or python3 tools/test_audit_size.py.
"""

from __future__ import annotations

import hashlib
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import audit_size  # noqa: E402


def _sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


class PackAccountingTest(unittest.TestCase):
    def _root(self, catalog_files: str, assets: dict[str, bytes],
              bundled: list[str]) -> Path:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        (root / "lib").mkdir()
        (root / "lib" / "content_packs.dart").write_text(
            "const List<ContentPack> kContentPackCatalog = [\n"
            + catalog_files + "\n];\n", encoding="utf-8")
        pubspec = "name: x\nflutter:\n  assets:\n" + "".join(
            f"    - {rel}\n" for rel in bundled)
        (root / "pubspec.yaml").write_text(pubspec, encoding="utf-8")
        for rel, data in assets.items():
            path = root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        return root

    def _pack(self, pack_id: str, name: str, data: bytes,
              size: int | None = None, sha: str | None = None) -> str:
        return (
            "  ContentPack(\n"
            f"    id: '{pack_id}',\n"
            "    kind: PackKind.translation,\n"
            "    version: '1.0.0',\n"
            "    files: [\n"
            "      PackFile(\n"
            f"        name: '{name}',\n"
            f"        sizeBytes: {len(data) if size is None else size},\n"
            f"        sha256: '{_sha(data) if sha is None else sha}',\n"
            "      ),\n"
            "    ],\n"
            "  ),")

    def test_projection_subtracts_only_bundled_catalog_files(self):
        pack_data, core = b"p" * 1000, b"c" * 400
        root = self._root(
            self._pack("translation-x", "x.json", pack_data),
            {"assets/translation/x.json": pack_data,
             "assets/quran/quran.json": core},
            ["assets/translation/x.json", "assets/quran/quran.json"])
        packs = audit_size.scan(root)["packs"]
        self.assertEqual(packs["problems"], [])
        self.assertEqual(packs["catalog_bytes"], 1000)
        self.assertEqual(packs["duplicated_bundled_bytes"], 1000)
        self.assertEqual(packs["projected_bundled_bytes"], 400)
        self.assertEqual(
            [f["path"] for f in packs["remaining_bundled"]],
            ["assets/quran/quran.json"])

    def test_already_unbundled_pack_file_is_not_subtracted_twice(self):
        pack_data, core = b"p" * 1000, b"c" * 400
        root = self._root(
            self._pack("translation-x", "x.json", pack_data),
            {"assets/translation/x.json": pack_data,
             "assets/quran/quran.json": core},
            ["assets/quran/quran.json"])  # pack file already removed
        packs = audit_size.scan(root)["packs"]
        self.assertEqual(packs["problems"], [])
        self.assertEqual(packs["duplicated_bundled_bytes"], 0)
        self.assertEqual(packs["projected_bundled_bytes"], 400)

    def test_size_and_sha_mismatch_are_problems(self):
        data = b"p" * 100
        root = self._root(
            self._pack("translation-x", "x.json", data,
                       size=999, sha=_sha(b"other")),
            {"assets/translation/x.json": data},
            ["assets/translation/x.json"])
        problems = audit_size.scan(root)["packs"]["problems"]
        self.assertEqual(len(problems), 2)
        self.assertTrue(any("size" in p for p in problems))
        self.assertTrue(any("sha256" in p for p in problems))

    def test_missing_and_ambiguous_basename_are_problems(self):
        data = b"p" * 100
        root = self._root(
            self._pack("translation-x", "x.json", data)
            + "\n" + self._pack("translation-y", "gone.json", data),
            {"assets/translation/x.json": data,
             "assets/riwayat/x.json": data},
            ["assets/translation/x.json"])
        problems = audit_size.scan(root)["packs"]["problems"]
        self.assertEqual(len(problems), 2)
        self.assertTrue(any("2 assets" in p for p in problems))
        self.assertTrue(any("0 assets" in p for p in problems))

    def test_no_catalog_is_empty_not_an_error(self):
        root = self._root("", {"assets/quran/quran.json": b"c" * 10},
                          ["assets/quran/quran.json"])
        packs = audit_size.scan(root)["packs"]
        self.assertEqual(packs["pack_count"], 0)
        self.assertEqual(packs["problems"], [])
        self.assertEqual(packs["projected_bundled_bytes"], 10)


if __name__ == "__main__":
    unittest.main()
