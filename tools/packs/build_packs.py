#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""بناء/تحقق خادم حزم المحتوى الثابت (Vercel) — Isghaa content-pack server.

مصدر الحقيقة الوحيد هو كتالوج التطبيق المضمّن
``app/lib/content_packs.dart`` (``kContentPackCatalog``): العميل لا يجلب
manifest بعيدًا أصلًا، بل يبني الرابط ``<baseUri>/<packId>/<version>/<fileName>``
ويتحقق من الحجم وبصمة SHA-256 المضمّنين فيه. هذا السكربت:

* ``build``  — ينسخ ملفات الحزم من ``app/assets`` إلى
  ``site/packs/<packId>/<version>/<fileName>`` (مسارات بإصدار لا تتغير
  محتواها أبدًا)، ويولّد ``ATTRIBUTION.txt`` لكل حزمة، وينسخ نص رخصة
  OFL بجانب خط الأردية، ويكتب ``site/packs/manifest.json``.
  مجلدات الحزم مولّدة ومستثناة من git (انظر ``.gitignore``) حتى لا
  يتضخم المستودع بنسخة ثانية من ~27MB؛ الـmanifest وحده يُحفظ في git.
* ``verify`` — يفشل (exit 1) عند أي اختلاف بين الكتالوج والأصول
  الفعلية والـmanifest المحفوظ، وعند غياب/اختلاف أي ملف في شجرة
  البناء إن وُجدت (أو دائمًا مع ``--require-built`` قبل النشر).

لا شبكة ولا نشر هنا: النشر خطوة يدوية موثقة في ``tools/packs/README.md``.
المحتوى المنشور يبقى بشروط مصادره (QuranEnc / مجمع الملك فهد / OFL)
لا AGPL؛ الـmanifest يحمل الإسناد ورقم الإصدار لكل حزمة.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CATALOG_DART = ROOT / "app" / "lib" / "content_packs.dart"
ASSETS = ROOT / "app" / "assets"
DEFAULT_OUT = ROOT / "site" / "packs"

# مجلدات الأصول التي قد يعيش فيها ملف حزمة؛ الاسم يجب أن يوجد مرة واحدة.
ASSET_DIRS = ("translation", "riwayat", "fonts")

# نفس قاعدة العميل (_safeSegment في content_packs.dart) حتى لا يخرج
# مسار منشور عن مجلد الحزم أبدًا.
SAFE_SEGMENT = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")

CONTENT_TYPES = {".json": "application/json", ".ttf": "font/ttf", ".txt": "text/plain; charset=utf-8"}

TERMS = {
    "translation": (
        "QuranEnc.com re-publishing terms: verbatim content, clear "
        "attribution to the publisher and QuranEnc.com, version number "
        "stated, latest source version kept, no inappropriate ads. "
        "Not covered by the app's AGPL license."
    ),
    "riwaya": (
        "King Fahd Glorious Quran Printing Complex (KFGQPC) terms: free "
        "use, no sale, no modification, with attribution. Manual reading "
        "only; never used for AI recitation correction (Hafs only). "
        "Not covered by the app's AGPL license."
    ),
}

# ملفات إضافية تُنشر بجانب ملفات الحزمة (ليست في كتالوج العميل ولا
# ينزّلها): نص رخصة الخط واجب المرافقة عند إعادة توزيع خط OFL.
EXTRA_SOURCES = {
    "translation-ur": [("OFL-NotoNastaliqUrdu.txt", ASSETS / "fonts" / "OFL-NotoNastaliqUrdu.txt")],
}
FILE_LICENSE = {
    "NotoNastaliqUrdu-Regular.ttf": "SIL Open Font License 1.1 (OFL-1.1); license text published alongside as OFL-NotoNastaliqUrdu.txt. Not AGPL.",
}


@dataclass
class PackFile:
    name: str
    size_bytes: int
    sha256: str
    is_font: bool = False


@dataclass
class Pack:
    id: str
    kind: str
    version: str
    source_note: str
    source_note_en: str | None
    font_family: str | None
    files: list[PackFile] = field(default_factory=list)

    @property
    def total_bytes(self) -> int:
        return sum(f.size_bytes for f in self.files)


def _dart_string(raw: str) -> str:
    """يفكّ هروب سلسلة Dart أحادية الاقتباس (\\uXXXX, \\', \\\\)."""
    out, i = [], 0
    while i < len(raw):
        c = raw[i]
        if c == "\\" and i + 1 < len(raw):
            nxt = raw[i + 1]
            if nxt == "u" and i + 5 < len(raw) + 1 and raw[i + 2] == "{":
                end = raw.index("}", i)
                out.append(chr(int(raw[i + 3 : end], 16)))
                i = end + 1
                continue
            if nxt == "u":
                out.append(chr(int(raw[i + 2 : i + 6], 16)))
                i += 6
                continue
            out.append({"n": "\n", "t": "\t", "r": "\r"}.get(nxt, nxt))
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


_STR = r"'((?:[^'\\]|\\.)*)'"


def _field(block: str, name: str) -> str | None:
    m = re.search(rf"\b{name}:\s*{_STR}", block)
    return _dart_string(m.group(1)) if m else None


def parse_catalog(dart_text: str) -> list[Pack]:
    """يستخرج kContentPackCatalog من مصدر Dart — بلا إعادة كتابة يدوية."""
    start = dart_text.index("kContentPackCatalog = [")
    end = dart_text.index("\n];", start)
    body = dart_text[start:end]
    packs: list[Pack] = []
    # كل حزمة تبدأ بـ ContentPack( وتنتهي قبل التالية.
    chunks = re.split(r"\n  ContentPack\(", body)[1:]
    for chunk in chunks:
        pack = Pack(
            id=_field(chunk, "id") or "",
            kind=(re.search(r"kind:\s*PackKind\.(\w+)", chunk) or [None, ""])[1],
            version=_field(chunk, "version") or "",
            source_note=_field(chunk, "sourceNote") or "",
            source_note_en=_field(chunk, "sourceNoteEn"),
            font_family=_field(chunk, "fontFamily"),
        )
        for fm in re.finditer(
            r"PackFile\(\s*name:\s*" + _STR + r",\s*sizeBytes:\s*(\d+),\s*sha256:\s*"
            r"(?:'([0-9a-f]+)'\s*)+?(,?\s*isFont:\s*true)?\s*,?\s*\)",
            chunk,
        ):
            pack.files.append(
                PackFile(
                    name=_dart_string(fm.group(1)),
                    size_bytes=int(fm.group(2)),
                    sha256=fm.group(3),
                    is_font=bool(fm.group(4)),
                )
            )
        packs.append(pack)
    return packs


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def asset_path(file_name: str) -> Path:
    hits = [ASSETS / d / file_name for d in ASSET_DIRS if (ASSETS / d / file_name).is_file()]
    if len(hits) != 1:
        raise FileNotFoundError(f"asset {file_name!r}: expected exactly 1 match, found {len(hits)}")
    return hits[0]


def attribution_text(pack: Pack) -> str:
    lines = [
        f"Isghaa content pack: {pack.id} (version {pack.version})",
        f"Attribution: {pack.source_note_en or pack.source_note}",
        f"الإسناد: {pack.source_note}",
        f"Terms: {TERMS[pack.kind]}",
        "Files (SHA-256):",
    ]
    lines += [f"  {f.name}  {f.size_bytes} bytes  {f.sha256}" for f in pack.files]
    return "\n".join(lines) + "\n"


def build_manifest(packs: list[Pack]) -> dict:
    """manifest حتمي (بلا طابع زمني) حتى يبقى diffه ذا معنى في git."""
    manifest_packs = []
    for pack in packs:
        files = []
        for f in pack.files:
            entry = {
                "name": f.name,
                "path": f"{pack.id}/{pack.version}/{f.name}",
                "sizeBytes": f.size_bytes,
                "sha256": f.sha256,
                "isFont": f.is_font,
                "contentType": CONTENT_TYPES.get(Path(f.name).suffix, "application/octet-stream"),
            }
            if f.name in FILE_LICENSE:
                entry["license"] = FILE_LICENSE[f.name]
            files.append(entry)
        extras = []
        attr = attribution_text(pack).encode("utf-8")
        extras.append(
            {
                "name": "ATTRIBUTION.txt",
                "path": f"{pack.id}/{pack.version}/ATTRIBUTION.txt",
                "sizeBytes": len(attr),
                "sha256": hashlib.sha256(attr).hexdigest(),
            }
        )
        for name, src in EXTRA_SOURCES.get(pack.id, []):
            extras.append(
                {
                    "name": name,
                    "path": f"{pack.id}/{pack.version}/{name}",
                    "sizeBytes": src.stat().st_size,
                    "sha256": sha256_of(src),
                }
            )
        entry = {
            "id": pack.id,
            "kind": pack.kind,
            "version": pack.version,
            "path": f"{pack.id}/{pack.version}/",
            "totalBytes": pack.total_bytes,
            "attribution": pack.source_note,
            "attributionEn": pack.source_note_en or pack.source_note,
            "terms": TERMS[pack.kind],
            "files": files,
            "extraFiles": extras,
        }
        if pack.font_family:
            entry["fontFamily"] = pack.font_family
        manifest_packs.append(entry)
    return {
        "schemaVersion": 1,
        "generatedFrom": "app/lib/content_packs.dart kContentPackCatalog; sizes and SHA-256 measured from app/assets",
        "basePath": "/packs/",
        "clientNote": (
            "The app does not fetch this manifest; its catalog is compiled in and it "
            "downloads <baseUri><packId>/<version>/<fileName> verifying size and SHA-256. "
            "baseUri must end with a slash (e.g. https://isghaa.vercel.app/packs/). "
            "This manifest is the server-side mirror for operations and verification."
        ),
        "packCount": len(manifest_packs),
        "fileCount": sum(len(p["files"]) for p in manifest_packs),
        "totalBytes": sum(p["totalBytes"] for p in manifest_packs),
        "packs": manifest_packs,
    }


def manifest_bytes(manifest: dict) -> bytes:
    return (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def check_catalog(packs: list[Pack]) -> list[str]:
    errors: list[str] = []
    if not packs:
        errors.append("catalog: no packs parsed")
    ids = set()
    for pack in packs:
        if pack.id in ids:
            errors.append(f"{pack.id}: duplicate pack id")
        ids.add(pack.id)
        for label, value in (("id", pack.id), ("version", pack.version)):
            if not SAFE_SEGMENT.match(value) or ".." in value:
                errors.append(f"{pack.id}: unsafe {label} {value!r}")
        if pack.kind not in TERMS:
            errors.append(f"{pack.id}: unknown kind {pack.kind!r}")
        if not pack.files:
            errors.append(f"{pack.id}: no files parsed")
        if not pack.source_note:
            errors.append(f"{pack.id}: missing attribution (sourceNote)")
        for f in pack.files:
            if not SAFE_SEGMENT.match(f.name) or ".." in f.name or "/" in f.name:
                errors.append(f"{pack.id}: unsafe file name {f.name!r}")
            if not SHA256_RE.match(f.sha256):
                errors.append(f"{pack.id}/{f.name}: malformed sha256 in catalog")
            try:
                src = asset_path(f.name)
            except FileNotFoundError as exc:
                errors.append(str(exc))
                continue
            size = src.stat().st_size
            if size != f.size_bytes:
                errors.append(f"{pack.id}/{f.name}: size catalog={f.size_bytes} asset={size}")
            digest = sha256_of(src)
            if digest != f.sha256:
                errors.append(f"{pack.id}/{f.name}: sha256 catalog={f.sha256} asset={digest}")
    return errors


def check_built_tree(packs: list[Pack], out: Path) -> list[str]:
    errors: list[str] = []
    for pack in packs:
        pack_dir = out / pack.id / pack.version
        expected = {f.name: (f.size_bytes, f.sha256) for f in pack.files}
        attr = attribution_text(pack).encode("utf-8")
        expected["ATTRIBUTION.txt"] = (len(attr), hashlib.sha256(attr).hexdigest())
        for name, src in EXTRA_SOURCES.get(pack.id, []):
            expected[name] = (src.stat().st_size, sha256_of(src))
        for name, (size, digest) in expected.items():
            target = pack_dir / name
            if not target.is_file():
                errors.append(f"built tree missing {pack.id}/{pack.version}/{name}")
                continue
            if target.stat().st_size != size:
                errors.append(f"built {pack.id}/{name}: size {target.stat().st_size} != {size}")
            elif sha256_of(target) != digest:
                errors.append(f"built {pack.id}/{name}: sha256 mismatch")
        if pack_dir.is_dir():
            for extra in sorted(p.name for p in pack_dir.iterdir() if p.is_file()):
                if extra not in expected:
                    errors.append(f"built tree has unexpected file {pack.id}/{pack.version}/{extra}")
    return errors


def do_build(packs: list[Pack], out: Path) -> None:
    for pack in packs:
        pack_dir = out / pack.id / pack.version
        pack_dir.mkdir(parents=True, exist_ok=True)
        for f in pack.files:
            shutil.copyfile(asset_path(f.name), pack_dir / f.name)
        (pack_dir / "ATTRIBUTION.txt").write_text(attribution_text(pack), encoding="utf-8")
        for name, src in EXTRA_SOURCES.get(pack.id, []):
            shutil.copyfile(src, pack_dir / name)
    (out / "manifest.json").write_bytes(manifest_bytes(build_manifest(packs)))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("build", "verify"))
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="packs output dir (default site/packs)")
    parser.add_argument("--require-built", action="store_true", help="verify: fail if built tree is absent")
    args = parser.parse_args(argv)

    packs = parse_catalog(CATALOG_DART.read_text(encoding="utf-8"))
    errors = check_catalog(packs)

    if args.command == "build" and not errors:
        do_build(packs, args.out)
        errors += check_built_tree(packs, args.out)

    # الـmanifest المحفوظ يجب أن يساوي المولّد من الكتالوج والأصول الآن.
    manifest_path = args.out / "manifest.json"
    if not manifest_path.is_file():
        errors.append(f"manifest missing: {manifest_path} (run build)")
    elif manifest_path.read_bytes() != manifest_bytes(build_manifest(packs)):
        errors.append("manifest.json differs from catalog+assets (run build and commit the result)")

    built_present = any((args.out / p.id).is_dir() for p in packs)
    if args.command == "verify":
        if built_present or args.require_built:
            errors += check_built_tree(packs, args.out)
        else:
            print("note: built pack tree absent (gitignored); verified catalog+assets+manifest only")

    total = sum(p.total_bytes for p in packs)
    print(f"packs={len(packs)} files={sum(len(p.files) for p in packs)} totalBytes={total}")
    if errors:
        for e in errors:
            print(f"FAIL {e}", file=sys.stderr)
        return 1
    print(f"OK {args.command}: catalog, assets, manifest" + (", built tree" if built_present else "") + " agree")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
