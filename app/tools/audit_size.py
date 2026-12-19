#!/usr/bin/env python3
"""Size/performance audit for the Isghaa (إصغاء) Flutter app.

Stdlib-only, read-only. Measures, with actual bytes:

* every file under ``assets/`` and ``lib/`` (raw size + gzip-9 estimate),
* per-directory totals and the largest files,
* which assets are actually bundled (listed in ``pubspec.yaml`` under
  ``flutter.assets`` / ``flutter.fonts``) vs. merely sitting in the repo,
* exact duplicates (same SHA-256) across assets + lib,
* whether each asset path is referenced from ``lib/`` or ``test/``,
* JSON minification headroom (parsed-equality preserving) for bundled JSON,
* downloadable content-pack accounting: the catalog parsed from
  ``lib/content_packs.dart`` (per-pack raw + gzip-9 bytes), each pack
  file matched to its bundled asset by unique basename and checked for
  exact size + SHA-256 agreement, the duplicated bundled bytes, and
  the projected bundled remainder if every catalog file left pubspec
  (``--check`` exits 1 on any catalog/asset mismatch),
* a logical benchmark of mushaf data loading that mirrors
  ``QuranData.load``/``QuranData.parse`` in ``lib/quran_data.dart``:
  read file -> UTF-8 decode -> jsonDecode -> build surah/offset/juz/page
  structures. This is a host-side logical measure, not an on-device one.

Usage:
    python3 tools/audit_size.py [--root DIR] [--format text|md|json]
                                [--top N] [--bench-runs N] [--no-bench]
                                [--check]

``--check`` still prints the report, then exits 1 if any catalog pack
file is missing from assets, ambiguous by basename, or disagrees with
its asset on size/SHA-256. Sizes are raw stored bytes; gzip-9 is a
package-compression estimate, NOT a promised download wire size (the
pack fetcher resumes by raw byte Range and verifies the raw hash, so
transport compression is the host's unverified choice).
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import re
import statistics
import sys
import time
from pathlib import Path

SCAN_DIRS = ("assets", "lib")
REFERENCE_DIRS = ("lib", "test")


def human(n: int) -> str:
    for unit in ("B", "KiB", "MiB", "GiB"):
        if abs(n) < 1024 or unit == "GiB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024  # type: ignore[assignment]
    return f"{n} B"


def bundled_assets(root: Path) -> set[str]:
    """Asset paths declared in pubspec.yaml (assets list + font assets).

    Deliberately a small line parser instead of a YAML dependency: it only
    needs ``- assets/...`` list items and ``asset: assets/...`` font lines
    inside the ``flutter:`` section.
    """
    pubspec = root / "pubspec.yaml"
    found: set[str] = set()
    if not pubspec.exists():
        return found
    in_flutter = False
    for line in pubspec.read_text(encoding="utf-8").splitlines():
        if re.match(r"^flutter:\s*$", line):
            in_flutter = True
            continue
        if in_flutter and re.match(r"^\S", line):
            in_flutter = False
        if not in_flutter:
            continue
        stripped = line.strip()
        # Accept quoted YAML scalars and trailing comments.
        m = re.match(r"^-\s+['\"]?(assets/[^'\"\s#]+)['\"]?\s*(?:#.*)?$",
                     stripped)
        if m:
            found.add(m.group(1))
        m = re.match(
            r"^(?:-\s+)?asset:\s+['\"]?(assets/[^'\"\s#]+)['\"]?\s*(?:#.*)?$",
            stripped)
        if m:
            found.add(m.group(1))
    return found


def pack_catalog(root: Path) -> list[dict]:
    """Parse kContentPackCatalog from lib/content_packs.dart.

    Same deliberate line/regex parsing as bundled_assets(): the catalog
    is a const list of ContentPack(id:, kind:, version:, files: [...])
    with PackFile(name:, sizeBytes:, sha256:) entries. Returns [] when
    the file or catalog is absent (synthetic roots in tests may omit
    it); a present-but-unparseable catalog yields packs with no files,
    which pack_accounting reports as a mismatch rather than hiding.
    """
    source = root / "lib" / "content_packs.dart"
    if not source.exists():
        return []
    text = source.read_text(encoding="utf-8", errors="ignore")
    packs = []
    for m in re.finditer(
            r"ContentPack\(\s*id:\s*'([^']+)',\s*kind:\s*PackKind\.(\w+),"
            r"(.*?)files:\s*\[(.*?)\n\s*\],", text, re.S):
        pack_id, kind, head, files_block = m.groups()
        version = re.search(r"version:\s*'([^']+)'", head)
        files = [
            {"name": name, "size_bytes": int(size), "sha256": sha}
            for name, size, sha in re.findall(
                r"name:\s*'([^']+)',\s*sizeBytes:\s*(\d+),\s*"
                r"sha256:\s*'([0-9a-f]{64})'", files_block)
        ]
        packs.append({
            "id": pack_id,
            "kind": kind,
            "version": version.group(1) if version else None,
            "files": files,
            "bytes": sum(f["size_bytes"] for f in files),
        })
    return packs


def pack_accounting(root: Path, files: list[dict]) -> dict:
    """Match catalog pack files to bundled assets; project removal.

    A pack file matches the unique asset with its basename (the same
    convention tools/packs/build_packs.py enforces for publishing).
    ``duplicated_bundled_bytes`` is what the install carries twice in
    effect today: downloadable as a pack AND still bundled. The
    projection subtracts only matched, currently-bundled catalog files
    from the bundled total, so it stays honest if a file was already
    unbundled. Bundled files in no pack are listed largest-first:
    they are the true floor (and next candidates) after migration.
    """
    assets = [f for f in files if f["path"].startswith("assets/")]
    by_basename: dict[str, list[dict]] = {}
    for f in assets:
        by_basename.setdefault(Path(f["path"]).name, []).append(f)
    bundled_bytes = sum(f["bytes"] for f in assets if f["bundled"])
    bundled_gzip = sum(f["gzip9_bytes"] for f in assets if f["bundled"])

    packs, problems = [], []
    catalog_paths: set[str] = set()
    duplicated = duplicated_gzip = 0
    for pack in pack_catalog(root):
        entry = {**pack, "gzip9_bytes": 0, "matched_files": 0}
        if not pack["files"]:
            problems.append(f"{pack['id']}: no PackFile entries parsed")
        for pf in pack["files"]:
            candidates = by_basename.get(pf["name"], [])
            if len(candidates) != 1:
                problems.append(
                    f"{pack['id']}/{pf['name']}: {len(candidates)} assets "
                    "with this basename (need exactly 1)")
                continue
            asset = candidates[0]
            catalog_paths.add(asset["path"])
            entry["matched_files"] += 1
            entry["gzip9_bytes"] += asset["gzip9_bytes"]
            if asset["bytes"] != pf["size_bytes"]:
                problems.append(
                    f"{pack['id']}/{pf['name']}: catalog size "
                    f"{pf['size_bytes']} != asset {asset['bytes']}")
            if asset["sha256"] != pf["sha256"]:
                problems.append(
                    f"{pack['id']}/{pf['name']}: catalog sha256 != asset "
                    f"{asset['path']}")
            if asset["bundled"]:
                duplicated += asset["bytes"]
                duplicated_gzip += asset["gzip9_bytes"]
        packs.append(entry)

    remaining = sorted(
        (f for f in assets
         if f["bundled"] and f["path"] not in catalog_paths),
        key=lambda f: -f["bytes"])
    return {
        "packs": packs,
        "pack_count": len(packs),
        "catalog_bytes": sum(p["bytes"] for p in packs),
        "catalog_gzip9_bytes": sum(p["gzip9_bytes"] for p in packs),
        "duplicated_bundled_bytes": duplicated,
        "duplicated_bundled_gzip9_bytes": duplicated_gzip,
        "projected_bundled_bytes": bundled_bytes - duplicated,
        "projected_bundled_gzip9_bytes": bundled_gzip - duplicated_gzip,
        "remaining_bundled": [
            {"path": f["path"], "bytes": f["bytes"],
             "gzip9_bytes": f["gzip9_bytes"]} for f in remaining],
        "problems": problems,
    }


def reference_corpus(root: Path) -> str:
    parts: list[str] = []
    for d in REFERENCE_DIRS:
        base = root / d
        if not base.exists():
            continue
        for p in sorted(base.rglob("*")):
            if p.is_file() and p.suffix in (".dart", ".yaml", ".md"):
                parts.append(p.read_text(encoding="utf-8", errors="ignore"))
    return "\n".join(parts)


def scan(root: Path) -> dict:
    bundled = bundled_assets(root)
    corpus = reference_corpus(root)
    files: list[dict] = []
    for d in SCAN_DIRS:
        base = root / d
        if not base.exists():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file():
                continue
            data = p.read_bytes()
            rel = p.relative_to(root).as_posix()
            entry = {
                "path": rel,
                "dir": str(Path(rel).parent),
                "bytes": len(data),
                "gzip9_bytes": len(gzip.compress(data, 9)),
                "sha256": hashlib.sha256(data).hexdigest(),
            }
            if rel.startswith("assets/"):
                # A directory entry (assets/foo/) bundles everything
                # directly under it in Flutter.
                entry["bundled"] = rel in bundled or any(
                    b.endswith("/") and rel.startswith(b)
                    and "/" not in rel[len(b):]
                    for b in bundled)
                entry["referenced_in_lib_or_test"] = rel in corpus
                if p.suffix == ".json":
                    try:
                        parsed = json.loads(data)
                        mini = json.dumps(
                            parsed, ensure_ascii=False, separators=(",", ":")
                        ).encode("utf-8")
                        entry["json_minified_bytes"] = len(mini)
                        entry["json_minify_saving_bytes"] = len(data) - len(mini)
                        entry["json_minify_gzip_saving_bytes"] = (
                            entry["gzip9_bytes"] - len(gzip.compress(mini, 9))
                        )
                    except (ValueError, UnicodeDecodeError):
                        entry["json_minified_bytes"] = None
            files.append(entry)

    # Per-directory totals (recursive for assets/<sub>, flat for lib).
    dirs: dict[str, dict] = {}
    for f in files:
        parts = Path(f["path"]).parts
        keys = [parts[0]]
        if len(parts) > 2:
            keys.append("/".join(parts[:2]))
        for key in keys:
            slot = dirs.setdefault(key, {"path": key, "files": 0, "bytes": 0,
                                          "gzip9_bytes": 0})
            slot["files"] += 1
            slot["bytes"] += f["bytes"]
            slot["gzip9_bytes"] += f["gzip9_bytes"]

    by_hash: dict[str, list[str]] = {}
    for f in files:
        by_hash.setdefault(f["sha256"], []).append(f["path"])
    duplicates = [
        {"sha256": h, "paths": sorted(paths),
         "bytes_each": next(f["bytes"] for f in files if f["sha256"] == h),
         "wasted_bytes": next(f["bytes"] for f in files if f["sha256"] == h)
         * (len(paths) - 1)}
        for h, paths in by_hash.items() if len(paths) > 1
    ]

    assets = [f for f in files if f["path"].startswith("assets/")]
    return {
        "root": str(root),
        "packs": pack_accounting(root, files),
        "files": sorted(files, key=lambda f: -f["bytes"]),
        "directories": sorted(dirs.values(), key=lambda d: -d["bytes"]),
        "duplicates": duplicates,
        "totals": {
            "assets_bytes": sum(f["bytes"] for f in assets),
            "assets_gzip9_bytes": sum(f["gzip9_bytes"] for f in assets),
            "bundled_bytes": sum(f["bytes"] for f in assets if f["bundled"]),
            "bundled_gzip9_bytes": sum(
                f["gzip9_bytes"] for f in assets if f["bundled"]),
            "unbundled_bytes": sum(
                f["bytes"] for f in assets if not f["bundled"]),
            "lib_bytes": sum(f["bytes"] for f in files
                             if f["path"].startswith("lib/")),
            "lib_files": sum(1 for f in files if f["path"].startswith("lib/")),
            "asset_files": len(assets),
        },
    }


def bench_quran(root: Path, runs: int) -> dict | None:
    """Mirror QuranData.parse logically and time each phase."""
    path = root / "assets/quran/quran.json"
    if not path.exists():
        return None

    def build(doc: dict) -> dict:
        offsets, total = [], 0
        for s in doc["surahs"]:
            offsets.append(total)
            total += len(s["verses"])
        starts = lambda key: [  # noqa: E731 - mirrors Dart starts()
            offsets[pair[0] - 1] + pair[1] - 1 for pair in doc[key]
        ]
        return {"surahs": len(doc["surahs"]), "ayahs": total,
                "juz": len(starts("juzStarts")),
                "pages": len(starts("pageStarts"))}

    phases = {"read": [], "utf8_decode": [], "json_parse": [],
              "build_model": [], "total": []}
    shape = None
    for _ in range(runs):
        t0 = time.perf_counter()
        raw = path.read_bytes()
        t1 = time.perf_counter()
        text = raw.decode("utf-8")
        t2 = time.perf_counter()
        doc = json.loads(text)
        t3 = time.perf_counter()
        shape = build(doc)
        t4 = time.perf_counter()
        for name, a, b in (("read", t0, t1), ("utf8_decode", t1, t2),
                           ("json_parse", t2, t3), ("build_model", t3, t4),
                           ("total", t0, t4)):
            phases[name].append((b - a) * 1000)

    def stats(values: list[float]) -> dict:
        ordered = sorted(values)
        return {"min_ms": round(ordered[0], 3),
                "median_ms": round(statistics.median(values), 3),
                "p95_ms": round(ordered[min(len(ordered) - 1,
                                             int(0.95 * len(ordered)))], 3),
                "max_ms": round(ordered[-1], 3),
                "first_ms": round(values[0], 3)}

    return {"file": "assets/quran/quran.json", "bytes": path.stat().st_size,
            "runs": runs, "shape": shape,
            "phases": {k: stats(v) for k, v in phases.items()}}


def render_text(report: dict, top: int) -> str:
    t = report["totals"]
    lines = [
        f"Root: {report['root']}",
        f"assets: {t['asset_files']} files, {human(t['assets_bytes'])} "
        f"(gzip9 {human(t['assets_gzip9_bytes'])})",
        f"  bundled (pubspec): {human(t['bundled_bytes'])} "
        f"(gzip9 {human(t['bundled_gzip9_bytes'])})",
        f"  NOT bundled (repo only): {human(t['unbundled_bytes'])}",
        f"lib: {t['lib_files']} files, {human(t['lib_bytes'])} (source; "
        "not compiled size)",
        "",
        "Directories:",
    ]
    for d in report["directories"]:
        lines.append(f"  {d['path']:<28} {d['files']:>3} files  "
                     f"{human(d['bytes']):>10}  gzip9 {human(d['gzip9_bytes'])}")
    lines += ["", f"Largest {top} files:"]
    for f in report["files"][:top]:
        tag = ""
        if "bundled" in f:
            tag = " bundled" if f["bundled"] else " NOT-bundled"
        lines.append(f"  {f['path']:<70} {human(f['bytes']):>10}  "
                     f"gzip9 {human(f['gzip9_bytes']):>10}{tag}")
    lines += ["", "Exact duplicates (same SHA-256):"]
    if report["duplicates"]:
        for dup in report["duplicates"]:
            lines.append(f"  {human(dup['bytes_each'])} each, wasted "
                         f"{human(dup['wasted_bytes'])}: "
                         + " == ".join(dup["paths"]))
    else:
        lines.append("  none")
    lines += ["", "Unbundled assets (in repo, not in the app package):"]
    unbundled = [f for f in report["files"]
                 if f.get("bundled") is False]
    if unbundled:
        for f in unbundled:
            ref = "referenced" if f["referenced_in_lib_or_test"] \
                else "unreferenced"
            lines.append(f"  {f['path']:<70} {human(f['bytes']):>10}  {ref}")
    else:
        lines.append("  none")
    lines += ["", "Bundled JSON minification headroom:"]
    for f in report["files"]:
        if f.get("bundled") and f.get("json_minify_saving_bytes") is not None:
            lines.append(
                f"  {f['path']:<45} raw saving "
                f"{human(f['json_minify_saving_bytes'])}, gzip saving "
                f"{human(f['json_minify_gzip_saving_bytes'])}")
    packs = report.get("packs") or {}
    if packs.get("pack_count"):
        lines += ["", "Downloadable content packs (catalog in "
                  "lib/content_packs.dart):",
                  "  raw = stored/downloaded bytes; gzip9 = package-"
                  "compression estimate, not wire size"]
        for p in packs["packs"]:
            lines.append(
                f"  {p['id']:<18} v{p['version'] or '?':<8} "
                f"{len(p['files'])} file(s)  raw {human(p['bytes']):>10}  "
                f"gzip9 {human(p['gzip9_bytes']):>10}")
        lines += [
            f"  catalog total: {human(packs['catalog_bytes'])} raw, "
            f"gzip9 {human(packs['catalog_gzip9_bytes'])}",
            f"  still bundled too (duplicated): "
            f"{human(packs['duplicated_bundled_bytes'])} raw, "
            f"gzip9 {human(packs['duplicated_bundled_gzip9_bytes'])}",
            f"  projected bundled after removing catalog files: "
            f"{human(packs['projected_bundled_bytes'])} raw, "
            f"gzip9 {human(packs['projected_bundled_gzip9_bytes'])}",
            "  remaining bundled (in no pack), largest first:",
        ]
        for f in packs["remaining_bundled"]:
            lines.append(f"    {f['path']:<55} {human(f['bytes']):>10}  "
                         f"gzip9 {human(f['gzip9_bytes']):>10}")
        if packs["problems"]:
            lines.append("  CATALOG/ASSET MISMATCHES:")
            lines += [f"    {p}" for p in packs["problems"]]
        else:
            lines.append("  catalog size+sha256 match assets: OK")
    bench = report.get("quran_bench")
    if bench:
        lines += ["", f"Quran load bench ({bench['file']}, "
                      f"{human(bench['bytes'])}, {bench['runs']} runs, "
                      f"shape {bench['shape']}):"]
        for name, s in bench["phases"].items():
            lines.append(f"  {name:<12} median {s['median_ms']:>8} ms  "
                         f"p95 {s['p95_ms']:>8} ms  first {s['first_ms']} ms")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", default=str(Path(__file__).resolve().parent.parent),
                    help="app root (default: parent of tools/)")
    ap.add_argument("--format", choices=("text", "md", "json"), default="text")
    ap.add_argument("--top", type=int, default=20)
    ap.add_argument("--bench-runs", type=int, default=30)
    ap.add_argument("--no-bench", action="store_true")
    ap.add_argument("--check", action="store_true",
                    help="exit 1 on any catalog/asset size or sha256 "
                         "mismatch (report still printed)")
    args = ap.parse_args(argv)
    if args.top < 0:
        ap.error("--top must be >= 0")
    if args.bench_runs < 1:
        ap.error("--bench-runs must be >= 1 (or pass --no-bench)")

    root = Path(args.root).resolve()
    report = scan(root)
    report["quran_bench"] = None if args.no_bench else bench_quran(
        root, args.bench_runs)
    if args.format == "json":
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:  # text and md share the plain rendering; md wraps in a fence
        body = render_text(report, args.top)
        print(f"```text\n{body}\n```" if args.format == "md" else body)
    if args.check and report["packs"]["problems"]:
        print("CHECK FAILED: catalog/asset mismatches above",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
