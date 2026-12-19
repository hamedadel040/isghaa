#!/usr/bin/env python3
"""Read-only checks for the *published* Isghaa site and content packs.

Stdlib only. No writes to the server: GET/HEAD/OPTIONS only, and pack
downloads are limited to small Range samples (never a full pack).

Run:
  python3 site/tests/check_live.py            # against https://isghaa.vercel.app
  python3 site/tests/check_live.py --offline  # local files only, no network

Live mode verifies: HTTP status of the basic pages/assets, security and
cache headers, content types, cleanUrls/trailing-slash redirects, a real
404, every same-origin link found on the six pages (resolved against the
*served* URL, so /en relative-link bugs are caught: links must answer 200
directly, without a redirect hop, and must not silently cross to the other
language), the packs manifest (counts/sizes self-consistent), a HEAD of
every pack file (size, immutable cache, CORS, content type), and Range
requests on one pack (206 + Content-Range + SHA-256 of the returned sample
compared with the same slice of the local file when present).

Offline mode verifies the same link rules against the local source files
(using each page's served URL) plus manifest-vs-local-files size/SHA-256,
so a source fix can be proven before publishing. It does not prove the
published site matches the source; only live mode does that.
"""
import argparse
import hashlib
import json
import sys
import urllib.error
import urllib.request
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlsplit

SITE = Path(__file__).resolve().parent.parent
DEFAULT_BASE = "https://isghaa.vercel.app"
# Served path -> (local file, language). Arabic is the default language.
PAGES = {
    "/": ("index.html", "ar"),
    "/privacy": ("privacy.html", "ar"),
    "/terms": ("terms.html", "ar"),
    "/en": ("en/index.html", "en"),
    "/en/privacy": ("en/privacy.html", "en"),
    "/en/terms": ("en/terms.html", "en"),
}
# path -> (content-type prefix, exact Cache-Control or None to only require
# a revalidating HTML cache policy)
ASSETS = {
    "/styles.css": ("text/css", "public, max-age=86400"),
    "/logo-temp.webp": ("image/webp", "public, max-age=86400"),
    "/robots.txt": ("text/plain", "public, max-age=3600"),
    "/sitemap.xml": ("application/xml", "public, max-age=3600"),
    "/packs/manifest.json": ("application/json",
                             "public, max-age=300, must-revalidate"),
}
PACK_CACHE = "public, max-age=31536000, immutable"
SECURITY = {
    "x-content-type-options": "nosniff",
    "referrer-policy": "strict-origin-when-cross-origin",
    "x-frame-options": "DENY",
}
errors, warnings, notes = [], [], []


def check(cond, msg):
    if not cond:
        errors.append(msg)
    return cond


class Links(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.refs = []   # (tag, url, attrs)
        self.ids = set()

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a:
            self.ids.add(a["id"])
        for key in ("href", "src"):
            if key in a:
                self.refs.append((tag, a[key], a))


def lang_of_path(path):
    return "en" if path == "/en" or path.startswith("/en/") else "ar"


def link_problems(page_path, page_lang, refs, base):
    """Yield problems for links resolved against the served page URL."""
    page_url = base + page_path
    for tag, url, attrs in refs:
        if url.startswith(("mailto:", "tel:", "data:")):
            continue
        absolute = urljoin(page_url, url)
        parts = urlsplit(absolute)
        if parts.netloc != urlsplit(base).netloc:
            if tag != "a":
                yield f"{page_path}: external resource via <{tag}> {url}"
            continue
        path = parts.path or "/"
        # trailingSlash:false + cleanUrls: a trailing slash (other than the
        # root) or a .html suffix costs a 308 hop on every click.
        if path != "/" and path.endswith("/"):
            yield f"{page_path}: link {url!r} -> {path} (trailing slash, 308 hop)"
        if path.endswith(".html"):
            yield f"{page_path}: link {url!r} -> {path} (.html suffix, 308 hop)"
        # A page link must stay in the page's language unless it is the
        # explicit language switch (hreflang). This catches relative links
        # on /en resolving to the Arabic pages.
        if tag == "a" and path in PAGES and not attrs.get("hreflang"):
            if lang_of_path(path) != page_lang:
                yield (f"{page_path}: link {url!r} -> {path} crosses to "
                       f"{lang_of_path(path)} without hreflang")


# ---------------------------------------------------------------- live mode

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def fetch(opener, url, method="GET", headers=None, timeout=20):
    # One retry on transport errors only (a dropped connection must not
    # masquerade as a site failure); HTTP statuses are never retried.
    last_exc = None
    for _ in range(2):
        req = urllib.request.Request(url, method=method, headers=headers or {})
        try:
            with opener.open(req, timeout=timeout) as resp:
                return (resp.status,
                        {k.lower(): v for k, v in resp.headers.items()},
                        resp.read())
        except urllib.error.HTTPError as exc:
            return exc.code, {k.lower(): v for k, v in exc.headers.items()}, exc.read()
        except Exception as exc:  # noqa: BLE001 - report, don't crash the run
            last_exc = exc
    errors.append(f"{method} {url}: {last_exc}")
    return None, {}, b""


def check_security(path, headers):
    for key, want in SECURITY.items():
        check(headers.get(key) == want,
              f"{path}: {key}={headers.get(key)!r} != {want!r}")
    csp = headers.get("content-security-policy", "")
    for token in ("default-src 'self'", "script-src 'none'",
                  "frame-ancestors 'none'", "connect-src 'none'"):
        check(token in csp, f"{path}: CSP missing {token!r}: {csp!r}")
    check("camera=()" in headers.get("permissions-policy", ""),
          f"{path}: Permissions-Policy={headers.get('permissions-policy')!r}")
    hsts = headers.get("strict-transport-security", "")
    check("max-age=" in hsts and int(hsts.split("max-age=")[1].split(";")[0]) >= 31536000,
          f"{path}: Strict-Transport-Security={hsts!r}")


def live(base, timeout):
    opener = urllib.request.build_opener(NoRedirect)
    page_bodies, page_ids = {}, {}

    for path in list(PAGES) + list(ASSETS):
        status, headers, body = fetch(opener, base + path, timeout=timeout)
        if status is None:
            continue
        check(status == 200, f"{path}: status {status} != 200")
        check_security(path, headers)
        want_type, want_cache = ASSETS.get(path, ("text/html", None))
        ctype = headers.get("content-type", "")
        check(ctype.startswith(want_type),
              f"{path}: content-type {ctype!r} does not start {want_type!r}")
        cache = headers.get("cache-control", "")
        if want_cache:
            check(cache == want_cache, f"{path}: cache-control {cache!r} != {want_cache!r}")
        else:  # HTML must revalidate so a publish is seen immediately
            check("max-age=0" in cache and "must-revalidate" in cache,
                  f"{path}: HTML cache-control {cache!r} does not revalidate")
        check(headers.get("accept-ranges") == "bytes",
              f"{path}: accept-ranges={headers.get('accept-ranges')!r}")
        if path in PAGES:
            page_bodies[path] = body
            parser = Links()
            parser.feed(body.decode("utf-8", "replace"))
            page_ids[path] = parser.ids
            local = SITE / PAGES[path][0]
            if local.exists():
                same = hashlib.sha256(body).hexdigest() == \
                    hashlib.sha256(local.read_bytes()).hexdigest()
                notes.append(f"{path}: {len(body)} bytes, "
                             f"{'identical to local source' if same else 'DIFFERS from local source'}")
        notes.append(f"{path}: {status} {ctype} cache={cache!r}")

    # Redirects: cleanUrls, trailing slash, http -> https.
    for path, want_loc in (("/privacy.html", "/privacy"), ("/en/", "/en"),
                           ("/packs/", "/packs")):
        status, headers, _ = fetch(opener, base + path, method="HEAD", timeout=timeout)
        check(status == 308 and headers.get("location") == want_loc,
              f"{path}: {status} Location={headers.get('location')!r}, want 308 {want_loc}")
    if base.startswith("https://"):
        status, headers, _ = fetch(opener, "http://" + base[8:] + "/",
                                   method="HEAD", timeout=timeout)
        check(status in (301, 308) and headers.get("location", "").startswith("https://"),
              f"http://: {status} Location={headers.get('location')!r}, want https redirect")

    # Real 404s (unknown path and the packs directory itself), with headers.
    for path in ("/definitely-not-a-page-check", "/packs"):
        status, headers, body = fetch(opener, base + path, timeout=timeout)
        check(status == 404, f"{path}: status {status} != 404")
        check(headers.get("content-type", "").startswith("text/html"),
              f"{path}: 404 content-type {headers.get('content-type')!r}")
        check_security(path, headers)
        check(b"noindex" in body, f"{path}: 404 body lacks noindex")

    # Every same-origin link on the six pages: resolves, stays in language,
    # answers 200 directly (no redirect hop), fragment target exists.
    targets = {}
    for path, (_, lang) in PAGES.items():
        if path not in page_bodies:
            continue
        parser = Links()
        parser.feed(page_bodies[path].decode("utf-8", "replace"))
        for problem in link_problems(path, lang, parser.refs, base):
            errors.append(problem)
        for tag, url, attrs in parser.refs:
            absolute = urljoin(base + path, url)
            parts = urlsplit(absolute)
            if parts.netloc == urlsplit(base).netloc:
                targets.setdefault(parts.path or "/", set()).add(parts.fragment)
            elif tag == "a":
                targets.setdefault(absolute, set())  # external, checked softly
    for target, fragments in sorted(targets.items()):
        if target.startswith("http"):
            status, _, _ = fetch(opener, target, method="HEAD", timeout=timeout)
            if status is None or status >= 400:
                warnings.append(f"external link {target}: HEAD status {status}")
            else:
                notes.append(f"external link {target}: HEAD {status}")
            continue
        status, headers, _ = fetch(opener, base + target, method="HEAD", timeout=timeout)
        check(status == 200, f"link target {target}: HEAD {status} != 200 (redirect or broken)")
        for frag in fragments:
            if frag and target in page_ids:
                check(frag in page_ids[target],
                      f"link target {target}#{frag}: no such id on that page")
    notes.append(f"links: {len(targets)} distinct targets checked")

    # Conditional request: ETag revalidation must answer 304.
    _, headers, _ = fetch(opener, base + "/", method="HEAD", timeout=timeout)
    if headers.get("etag"):
        status, _, body = fetch(opener, base + "/",
                                headers={"If-None-Match": headers["etag"]},
                                timeout=timeout)
        check(status == 304 and not body,
              f"/ If-None-Match: status {status}, body {len(body)} bytes, want 304 empty")
        notes.append(f"/ ETag {headers['etag']} revalidates with 304")

    # --- packs manifest + every pack file (HEAD only) ---
    status, headers, body = fetch(opener, base + "/packs/manifest.json", timeout=timeout)
    if status != 200:
        return
    check(headers.get("access-control-allow-origin") == "*",
          f"manifest: ACAO={headers.get('access-control-allow-origin')!r}")
    manifest = json.loads(body)
    local_manifest = SITE / "packs" / "manifest.json"
    if local_manifest.exists():
        same = hashlib.sha256(body).hexdigest() == \
            hashlib.sha256(local_manifest.read_bytes()).hexdigest()
        notes.append(f"manifest: {'identical to local' if same else 'DIFFERS from local'}")
    check_manifest_shape(manifest)

    all_files = []
    for pack in manifest["packs"]:
        all_files += pack["files"] + pack.get("extraFiles", [])
    for entry in all_files:
        path = "/packs/" + entry["path"]
        status, headers, _ = fetch(opener, base + path, method="HEAD", timeout=timeout)
        if status is None:
            continue
        check(status == 200, f"{path}: HEAD {status} != 200")
        check(headers.get("content-length") == str(entry["sizeBytes"]),
              f"{path}: content-length {headers.get('content-length')} != {entry['sizeBytes']}")
        check(headers.get("cache-control") == PACK_CACHE,
              f"{path}: cache-control {headers.get('cache-control')!r} != {PACK_CACHE!r}")
        check(headers.get("access-control-allow-origin") == "*",
              f"{path}: ACAO={headers.get('access-control-allow-origin')!r}")
        check(headers.get("accept-ranges") == "bytes",
              f"{path}: accept-ranges={headers.get('accept-ranges')!r}")
        want_type = entry.get("contentType") or "text/plain"
        check(headers.get("content-type", "").startswith(want_type),
              f"{path}: content-type {headers.get('content-type')!r}, want {want_type}")
    notes.append(f"packs: HEAD-checked {len(all_files)} files "
                 f"({manifest['packCount']} packs, {manifest['totalBytes']} bytes total)")

    # CORS preflight for the manifest (simple GETs need none, but a browser
    # client sending custom headers would preflight).
    status, headers, _ = fetch(opener, base + "/packs/manifest.json", method="OPTIONS",
                               headers={"Origin": "https://example.com",
                                        "Access-Control-Request-Method": "GET"},
                               timeout=timeout)
    check(status in (200, 204) and headers.get("access-control-allow-origin") == "*",
          f"manifest OPTIONS preflight: {status} ACAO={headers.get('access-control-allow-origin')!r}")
    if not headers.get("access-control-allow-methods"):
        warnings.append("manifest preflight returns no Access-Control-Allow-Methods/"
                        "Allow-Headers; simple cross-origin GETs still work")

    # --- Range samples on one pack file (small, never a full download) ---
    sample = manifest["packs"][0]["files"][0]
    size, path = sample["sizeBytes"], "/packs/" + sample["path"]
    local_file = SITE / "packs" / sample["path"]
    local_bytes = local_file.read_bytes() if local_file.exists() else None
    ranges = [("bytes=0-1023", 0, 1023),
              ("bytes=100000-100999", 100000, 100999),
              ("bytes=-512", size - 512, size - 1)]
    for header, start, end in ranges:
        status, headers, body = fetch(opener, base + path,
                                      headers={"Range": header,
                                               "Accept-Encoding": "identity"},
                                      timeout=timeout)
        check(status == 206, f"{path} Range {header}: status {status} != 206")
        check(headers.get("content-range") == f"bytes {start}-{end}/{size}",
              f"{path} Range {header}: content-range {headers.get('content-range')!r}")
        check(headers.get("content-length") == str(end - start + 1)
              and len(body) == end - start + 1,
              f"{path} Range {header}: length header={headers.get('content-length')} body={len(body)}")
        check(headers.get("cache-control") == PACK_CACHE,
              f"{path} Range {header}: cache-control {headers.get('cache-control')!r}")
        digest = hashlib.sha256(body).hexdigest()
        if local_bytes is not None:
            want = hashlib.sha256(local_bytes[start:end + 1]).hexdigest()
            check(digest == want,
                  f"{path} Range {header}: sample sha256 {digest} != local slice {want}")
        notes.append(f"range {header} on {sample['path']}: 206, "
                     f"{len(body)} bytes, sha256={digest[:16]}…"
                     f"{' == local slice' if local_bytes is not None else ' (no local file)'}")

    # Unsatisfiable range on the smallest extra file (bounded body either way).
    extras = [e for p in manifest["packs"] for e in p.get("extraFiles", [])]
    small = min(extras, key=lambda e: e["sizeBytes"])
    status, headers, body = fetch(opener, base + "/packs/" + small["path"],
                                  headers={"Range": f"bytes={small['sizeBytes'] + 1000}-"},
                                  timeout=timeout)
    check(status == 416, f"{small['path']} unsatisfiable Range: status {status} != 416")
    check(headers.get("content-range") == f"bytes */{small['sizeBytes']}",
          f"{small['path']} 416 content-range {headers.get('content-range')!r}")
    if len(body) >= small["sizeBytes"]:
        warnings.append(f"416 response carries the full {len(body)}-byte body "
                        f"({small['path']}); clients must not treat it as a partial "
                        "download (platform behaviour, not fixable in vercel.json)")
    notes.append(f"range unsatisfiable on {small['path']}: 416, body {len(body)} bytes")


def check_manifest_shape(manifest):
    check(manifest.get("basePath") == "/packs/",
          f"manifest basePath={manifest.get('basePath')!r}")
    check(manifest.get("packCount") == len(manifest["packs"]),
          f"manifest packCount={manifest.get('packCount')} != {len(manifest['packs'])}")
    files = [f for p in manifest["packs"] for f in p["files"]]
    check(manifest.get("fileCount") == len(files),
          f"manifest fileCount={manifest.get('fileCount')} != {len(files)}")
    check(manifest.get("totalBytes") == sum(f["sizeBytes"] for f in files),
          f"manifest totalBytes={manifest.get('totalBytes')} != sum of file sizes")
    for pack in manifest["packs"]:
        check(pack["totalBytes"] == sum(f["sizeBytes"] for f in pack["files"]),
              f"pack {pack['id']}: totalBytes != sum of its files")
        for entry in pack["files"] + pack.get("extraFiles", []):
            check(entry["path"].startswith(pack["path"]),
                  f"pack {pack['id']}: file path {entry['path']} outside {pack['path']}")


# -------------------------------------------------------------- offline mode

def offline(base):
    ids = {}
    parsed = {}
    for path, (rel, lang) in PAGES.items():
        text = (SITE / rel).read_text(encoding="utf-8")
        parser = Links()
        parser.feed(text)
        parsed[path], ids[path] = parser, parser.ids
    for path, (rel, lang) in PAGES.items():
        for problem in link_problems(path, lang, parsed[path].refs, base):
            errors.append(problem)
        for tag, url, attrs in parsed[path].refs:
            parts = urlsplit(urljoin(base + path, url))
            if parts.netloc != urlsplit(base).netloc:
                continue
            target = parts.path or "/"
            if target in PAGES:
                if parts.fragment:
                    check(parts.fragment in ids[target],
                          f"{path}: {url} -> {target}#{parts.fragment} has no such id")
            else:  # asset: must exist as a file under site/
                check((SITE / target.lstrip("/")).exists(),
                      f"{path}: {url} -> {target} has no local file")
    notes.append(f"offline links: {len(PAGES)} pages resolved against served URLs")

    vercel = json.loads((SITE / "vercel.json").read_text(encoding="utf-8"))
    check(vercel.get("cleanUrls") is True and vercel.get("trailingSlash") is False,
          "vercel.json: cleanUrls/trailingSlash changed; link rules assume both")
    header_rules = {rule["source"]: {h["key"]: h["value"] for h in rule["headers"]}
                    for rule in vercel.get("headers", [])}
    check(header_rules.get("/packs/:pack/:version/:file", {}).get("Cache-Control")
          == PACK_CACHE, "vercel.json: pack immutable cache rule missing/changed")
    check(header_rules.get("/packs/manifest.json", {}).get("Cache-Control")
          == ASSETS["/packs/manifest.json"][1],
          "vercel.json: manifest cache rule missing/changed")
    global_headers = header_rules.get("/(.*)", {})
    for key in ("Content-Security-Policy", "X-Content-Type-Options",
                "Referrer-Policy", "X-Frame-Options", "Permissions-Policy"):
        check(key in global_headers, f"vercel.json: global header {key} missing")

    manifest = json.loads((SITE / "packs" / "manifest.json").read_text(encoding="utf-8"))
    check_manifest_shape(manifest)
    count = 0
    for pack in manifest["packs"]:
        for entry in pack["files"] + pack.get("extraFiles", []):
            local = SITE / "packs" / entry["path"]
            if not check(local.exists(), f"local pack file missing: {entry['path']}"):
                continue
            data = local.read_bytes()
            check(len(data) == entry["sizeBytes"],
                  f"{entry['path']}: local size {len(data)} != manifest {entry['sizeBytes']}")
            check(hashlib.sha256(data).hexdigest() == entry["sha256"],
                  f"{entry['path']}: local sha256 != manifest sha256")
            count += 1
    notes.append(f"offline packs: {count} local files match manifest size+sha256")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--base", default=DEFAULT_BASE)
    ap.add_argument("--offline", action="store_true",
                    help="check local source only, no network")
    ap.add_argument("--timeout", type=float, default=20)
    args = ap.parse_args()
    base = args.base.rstrip("/")
    if args.offline:
        offline(base)
    else:
        live(base, args.timeout)
    for note in notes:
        print(" ", note)
    for warning in warnings:
        print("  WARN:", warning)
    if errors:
        print(f"\nFAIL ({len(errors)}):")
        for error in errors:
            print(" -", error)
        return 1
    print(f"\nOK: {'offline source' if args.offline else base} checks passed"
          f"{f' with {len(warnings)} warning(s)' if warnings else ''}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
