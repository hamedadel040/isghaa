#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""اختبارات خادم حزم المحتوى: manifest مقابل كتالوج العميل والأصول.

تشغيل: python3 -m unittest discover -s tools/packs -v   (من جذر المشروع)
بلا شبكة؛ البناء في مجلد مؤقت، والعبث بنسخ مؤقتة فقط.
"""

import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from urllib.parse import urljoin

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_packs as bp  # noqa: E402


class CatalogTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.packs = bp.parse_catalog(bp.CATALOG_DART.read_text(encoding="utf-8"))

    def test_catalog_shape(self):
        self.assertEqual(len(self.packs), 14)  # 11 ترجمة + 3 روايات
        self.assertEqual(sum(len(p.files) for p in self.packs), 18)
        kinds = [p.kind for p in self.packs]
        self.assertEqual(kinds.count("translation"), 11)
        self.assertEqual(kinds.count("riwaya"), 3)
        for pack in self.packs:
            self.assertTrue(pack.source_note, pack.id)  # الإسناد شرط ترخيص

    def test_catalog_matches_assets(self):
        # الحجم والبصمة في الكتالوج = المقاس من الأصل الفعلي، لكل ملف.
        self.assertEqual(bp.check_catalog(self.packs), [])

    def test_manifest_mirrors_client_remote_path(self):
        # العميل يطلب baseUri.resolve('<id>/<version>/<name>')؛ مسار
        # الـmanifest يجب أن يكون نفسه حرفيًا، وbaseUri بشرطة أخيرة.
        manifest = bp.build_manifest(self.packs)
        self.assertEqual(manifest["packCount"], 14)
        self.assertEqual(manifest["totalBytes"], sum(p.total_bytes for p in self.packs))
        by_id = {p.id: p for p in self.packs}
        for entry in manifest["packs"]:
            pack = by_id[entry["id"]]
            self.assertEqual(entry["version"], pack.version)
            self.assertEqual(entry["attribution"], pack.source_note)
            for f_entry, f in zip(entry["files"], pack.files):
                self.assertEqual(f_entry["path"], f"{pack.id}/{pack.version}/{f.name}")
                self.assertEqual(f_entry["sizeBytes"], f.size_bytes)
                self.assertEqual(f_entry["sha256"], f.sha256)
                url = urljoin("https://isghaa.vercel.app/packs/", f_entry["path"])
                self.assertEqual(
                    url,
                    f"https://isghaa.vercel.app/packs/{pack.id}/{pack.version}/{f.name}",
                )

    def test_committed_manifest_is_current(self):
        committed = (bp.DEFAULT_OUT / "manifest.json").read_bytes()
        self.assertEqual(committed, bp.manifest_bytes(bp.build_manifest(self.packs)))
        json.loads(committed)  # JSON صالح

    def test_manifest_is_deterministic(self):
        self.assertEqual(
            bp.manifest_bytes(bp.build_manifest(self.packs)),
            bp.manifest_bytes(bp.build_manifest(self.packs)),
        )

    def test_urdu_font_carries_ofl(self):
        manifest = bp.build_manifest(self.packs)
        urdu = next(p for p in manifest["packs"] if p["id"] == "translation-ur")
        font = next(f for f in urdu["files"] if f["isFont"])
        self.assertIn("OFL-1.1", font["license"])
        self.assertIn("OFL-NotoNastaliqUrdu.txt", [e["name"] for e in urdu["extraFiles"]])


class BuiltTreeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.packs = bp.parse_catalog(bp.CATALOG_DART.read_text(encoding="utf-8"))

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="isghaa-packs-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        bp.do_build(self.packs, self.tmp)

    def test_built_tree_verifies(self):
        self.assertEqual(bp.check_built_tree(self.packs, self.tmp), [])

    def test_tampered_byte_fails(self):
        target = self.tmp / "translation-en" / "1.0.22" / "english_rwwad.json"
        data = bytearray(target.read_bytes())
        data[100] ^= 0xFF
        target.write_bytes(bytes(data))
        errors = bp.check_built_tree(self.packs, self.tmp)
        self.assertTrue(any("sha256 mismatch" in e for e in errors), errors)

    def test_missing_file_fails(self):
        (self.tmp / "riwaya-warsh" / "0.10" / "warsh.10.ttf").unlink()
        errors = bp.check_built_tree(self.packs, self.tmp)
        self.assertTrue(any("missing" in e for e in errors), errors)

    def test_unexpected_file_fails(self):
        (self.tmp / "translation-en" / "1.0.22" / "evil.json").write_text("{}")
        errors = bp.check_built_tree(self.packs, self.tmp)
        self.assertTrue(any("unexpected" in e for e in errors), errors)


class SafetyTest(unittest.TestCase):
    def test_unsafe_segments_rejected(self):
        pack = bp.Pack(
            id="../evil", kind="translation", version="1.0",
            source_note="x", source_note_en=None, font_family=None,
            files=[bp.PackFile("../evil.json", 1, "0" * 64)],
        )
        errors = bp.check_catalog([pack])
        self.assertTrue(any("unsafe id" in e for e in errors), errors)
        self.assertTrue(any("unsafe file name" in e for e in errors), errors)


if __name__ == "__main__":
    unittest.main()
