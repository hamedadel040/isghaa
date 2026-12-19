#!/usr/bin/env python3
"""Local checks for the Isghaa static site. Stdlib only, no network.

Run:  python3 site/tests/check_site.py
Checks: doctype/lang/dir/title/meta, single h1, heading order, unique ids,
img alt, internal links resolve (Vercel cleanUrls aware), the only external
link is the project GitHub repo (own-domain canonical/hreflang excepted),
no executable <script>/external resources/tracking (non-executable
application/ld+json data blocks are parsed and must carry no ratings,
prices, or offers), required honesty phrases, forbidden claims, WCAG
contrast of the palette, and SEO metadata: canonical/hreflang/OG/Twitter
per indexable page, sitemap.xml listing exactly those pages, and a
robots.txt that blocks nothing and points at the sitemap.
"""
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

SITE = Path(__file__).resolve().parent.parent
PAGES = {
    "index.html": ("ar", "rtl"),
    "features.html": ("ar", "rtl"),
    "mushaf.html": ("ar", "rtl"),
    "tasmee.html": ("ar", "rtl"),
    "hifz.html": ("ar", "rtl"),
    "worship.html": ("ar", "rtl"),
    "complex.html": ("ar", "rtl"),
    "family.html": ("ar", "rtl"),
    "faq.html": ("ar", "rtl"),
    "download.html": ("ar", "rtl"),
    "about.html": ("ar", "rtl"),
    "privacy.html": ("ar", "rtl"),
    "terms.html": ("ar", "rtl"),
    "en/index.html": ("en", "ltr"),
    "en/features.html": ("en", "ltr"),
    "en/mushaf.html": ("en", "ltr"),
    "en/tasmee.html": ("en", "ltr"),
    "en/hifz.html": ("en", "ltr"),
    "en/worship.html": ("en", "ltr"),
    "en/complex.html": ("en", "ltr"),
    "en/family.html": ("en", "ltr"),
    "en/faq.html": ("en", "ltr"),
    "en/download.html": ("en", "ltr"),
    "en/about.html": ("en", "ltr"),
    "en/privacy.html": ("en", "ltr"),
    "en/terms.html": ("en", "ltr"),
    "developers.html": ("ar", "rtl"),
    "404.html": ("ar", "rtl"),
}
GITHUB = "https://github.com/hamedadel040/isghaa"
BASE = "https://isghaa.vercel.app"
OG_IMAGE = f"{BASE}/logo-temp.webp"  # temporary logo, 640x640; replace before launch
# Indexable pages: rel -> (canonical path, ar alternate path, en alternate path).
# Arabic is the default language, so x-default must equal the ar alternate.
SEO = {
    "index.html": ("/", "/", "/en"),
    "features.html": ("/features", "/features", "/en/features"),
    "mushaf.html": ("/mushaf", "/mushaf", "/en/mushaf"),
    "tasmee.html": ("/tasmee", "/tasmee", "/en/tasmee"),
    "hifz.html": ("/hifz", "/hifz", "/en/hifz"),
    "worship.html": ("/worship", "/worship", "/en/worship"),
    "complex.html": ("/complex", "/complex", "/en/complex"),
    "family.html": ("/family", "/family", "/en/family"),
    "faq.html": ("/faq", "/faq", "/en/faq"),
    "download.html": ("/download", "/download", "/en/download"),
    "about.html": ("/about", "/about", "/en/about"),
    "privacy.html": ("/privacy", "/privacy", "/en/privacy"),
    "terms.html": ("/terms", "/terms", "/en/terms"),
    "en/index.html": ("/en", "/", "/en"),
    "en/features.html": ("/en/features", "/features", "/en/features"),
    "en/mushaf.html": ("/en/mushaf", "/mushaf", "/en/mushaf"),
    "en/tasmee.html": ("/en/tasmee", "/tasmee", "/en/tasmee"),
    "en/hifz.html": ("/en/hifz", "/hifz", "/en/hifz"),
    "en/worship.html": ("/en/worship", "/worship", "/en/worship"),
    "en/complex.html": ("/en/complex", "/complex", "/en/complex"),
    "en/family.html": ("/en/family", "/family", "/en/family"),
    "en/faq.html": ("/en/faq", "/faq", "/en/faq"),
    "en/download.html": ("/en/download", "/download", "/en/download"),
    "en/about.html": ("/en/about", "/about", "/en/about"),
    "en/privacy.html": ("/en/privacy", "/privacy", "/en/privacy"),
    "en/terms.html": ("/en/terms", "/terms", "/en/terms"),
}
# JSON-LD must never invent ratings, prices, or offers.
LD_FORBIDDEN_KEYS = {"aggregateRating", "ratingValue", "review", "offers",
                     "price", "priceCurrency"}
REQUIRED = {
    "index.html": ["حفص فقط", "مؤقت", "قريبًا", "بلا إعلانات", "بلا اشتراكات",
                   "لا اعتماد", "غير مفعّل"],
    "tasmee.html": ["حفص فقط", "ليس بديلًا"],
    "download.html": ["قريبًا", "لا نسخة"],
    "en/tasmee.html": ["Hafs only", "not a replacement"],
    "en/download.html": ["coming soon", "No published"],
    "en/index.html": ["Hafs", "temporary", "coming soon", "no ads", "no subscriptions",
                      "No documented scholarly approval", "not enabled"],
    "privacy.html": ["مسودة قبل الإطلاق", "بلا ملفات تعريف ارتباط"],
    "en/privacy.html": ["Pre-launch draft", "no cookies"],
    "terms.html": ["مسودة قبل الإطلاق", "حفص فقط"],
    "en/terms.html": ["Pre-launch draft", "Hafs-only"],
    "developers.html": ["مفتوح المصدر", "AGPL-3.0-or-later", GITHUB],
}
# Claims that must never appear (see docs/store-listing.md prohibited table).
FORBIDDEN = ["95%", "٩٥٪", "الأفضل", "الأقوى", "ملايين المستخدمين",
             "بديل الشيخ", "احصل على إجازة", "خصوصية ١٠٠٪", "100% privacy",
             "best Quran app", "millions of users", "download now",
             "حمّل الآن", "نزّل الآن", "®", "علامة مسجلة", "registered trademark",
             "googletagmanager", "google-analytics", "gtag(", "facebook.net",
             "hotjar", "mixpanel", "segment.io"]


class Page(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.tags, self.ids, self.links, self.imgs = [], [], [], []
        self.headings, self.title, self._in_title = [], "", False
        self.html_attrs, self.metas = {}, []
        self.link_tags, self.scripts, self._script = [], [], None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.tags.append(tag)
        if tag == "html":
            self.html_attrs = a
        if tag == "meta":
            self.metas.append(a)
        if tag == "link":
            self.link_tags.append(a)
        if tag == "script":
            self._script = [a.get("type", ""), ""]
        if tag == "title":
            self._in_title = True
        if "id" in a:
            self.ids.append(a["id"])
        if re.fullmatch(r"h[1-6]", tag):
            self.headings.append(int(tag[1]))
        for key in ("href", "src"):
            if key in a:
                self.links.append((tag, key, a[key], a))
        if tag == "img":
            self.imgs.append(a)

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False
        if tag == "script" and self._script is not None:
            self.scripts.append(tuple(self._script))
            self._script = None

    def handle_data(self, data):
        if self._in_title:
            self.title += data
        if self._script is not None:
            self._script[1] += data


def resolve(page_rel: str, url: str):
    """Return (kind, target_path_or_None). kind: fragment|external|internal."""
    parts = urlsplit(url)
    if parts.scheme in ("http", "https"):
        return "external", url
    if not parts.path:
        return "fragment", parts.fragment
    if parts.path.startswith("/"):
        target = SITE / unquote(parts.path.lstrip("/"))
    else:
        target = (SITE / page_rel).parent / unquote(parts.path)
    # cleanUrls: /privacy -> privacy.html ; directory -> index.html.
    # Path.exists() resolves ".." segments against the real filesystem.
    candidates = [target, target.with_suffix(".html"), target / "index.html"]
    if any(c.exists() for c in candidates):
        return "internal", parts.fragment
    return "missing", url


def luminance(hex_color: str) -> float:
    rgb = [int(hex_color[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    rgb = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb]
    return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]


def contrast(fg: str, bg: str) -> float:
    lo, hi = sorted([luminance(fg), luminance(bg)])
    return (hi + 0.05) / (lo + 0.05)


def main() -> int:
    errors, notes = [], []
    ids_by_page = {}
    seen_titles, seen_descs = {}, {}
    for rel, (lang, direction) in PAGES.items():
        path = SITE / rel
        if not path.exists():
            errors.append(f"{rel}: missing file")
            continue
        text = path.read_text(encoding="utf-8")
        if not text.lstrip().lower().startswith("<!doctype html>"):
            errors.append(f"{rel}: missing doctype")
        page = Page()
        page.feed(text)
        ids_by_page[rel] = set(page.ids)
        if page.html_attrs.get("lang") != lang or page.html_attrs.get("dir") != direction:
            errors.append(f"{rel}: html lang/dir != {lang}/{direction}: {page.html_attrs}")
        if not page.title.strip():
            errors.append(f"{rel}: empty <title>")
        names = {m.get("name") for m in page.metas}
        for needed in ("viewport", "description", "color-scheme"):
            if needed not in names and rel != "404.html":
                errors.append(f"{rel}: missing meta {needed}")
        if page.headings.count(1) != 1:
            errors.append(f"{rel}: expected exactly one h1, got {page.headings}")
        for prev, cur in zip(page.headings, page.headings[1:]):
            if cur > prev + 1:
                errors.append(f"{rel}: heading jump h{prev} -> h{cur}")
        if len(page.ids) != len(set(page.ids)):
            errors.append(f"{rel}: duplicate ids {page.ids}")
        if "main" not in page.ids:
            errors.append(f"{rel}: no id=main landmark target")
        if "form" in page.tags or "iframe" in page.tags:
            errors.append(f"{rel}: form/iframe present (site must have none)")
        for stype, body in page.scripts:
            if stype != "application/ld+json":
                errors.append(f"{rel}: executable script present (type={stype!r})")
                continue
            try:
                ld = json.loads(body)
            except Exception as exc:  # noqa: BLE001
                errors.append(f"{rel}: invalid JSON-LD: {exc}")
                continue
            if ld.get("@context") != "https://schema.org":
                errors.append(f"{rel}: JSON-LD @context != schema.org")
            stack = [ld]
            while stack:
                node = stack.pop()
                if isinstance(node, dict):
                    bad = LD_FORBIDDEN_KEYS & node.keys()
                    if bad:
                        errors.append(f"{rel}: JSON-LD invents {sorted(bad)}")
                    stack.extend(node.values())
                elif isinstance(node, list):
                    stack.extend(node)
        for img in page.imgs:
            if "alt" not in img:
                errors.append(f"{rel}: img without alt: {img}")
            if "width" not in img or "height" not in img:
                errors.append(f"{rel}: img without width/height: {img}")
        for tag, key, url, attrs in page.links:
            kind, extra = resolve(rel, url)
            if kind == "external":
                own_seo = (tag == "link" and url.startswith(BASE + "/")
                           and attrs.get("rel") in ("canonical", "alternate"))
                if url != GITHUB and not own_seo:
                    errors.append(f"{rel}: unexpected external {key}={url}")
                if tag != "a" and not own_seo:
                    errors.append(f"{rel}: external resource loaded via <{tag}> {url}")
            elif kind == "missing":
                errors.append(f"{rel}: broken internal link {url}")
            elif kind == "fragment" and extra and extra not in page.ids:
                errors.append(f"{rel}: fragment #{extra} has no matching id")
        for phrase in REQUIRED.get(rel, []):
            if phrase not in text:
                errors.append(f"{rel}: required phrase missing: {phrase!r}")
        lowered = text.lower()
        if rel != "developers.html":
            for phrase in ("مفتوح المصدر", "open source", "open-source"):
                if phrase in lowered:
                    errors.append(f"{rel}: developer-only phrasing outside developers page: {phrase!r}")
        for phrase in FORBIDDEN:
            if phrase.lower() in lowered:
                errors.append(f"{rel}: forbidden claim/tracker present: {phrase!r}")

        # --- SEO metadata ---
        meta = {}
        for m in page.metas:
            meta.setdefault(m.get("property") or m.get("name"), []).append(m.get("content", ""))
        desc = (meta.get("description") or [""])[0]
        if rel in SEO:
            canon_path, ar_path, en_path = SEO[rel]
            canon = BASE + canon_path
            canonicals = [l.get("href") for l in page.link_tags if l.get("rel") == "canonical"]
            if canonicals != [canon]:
                errors.append(f"{rel}: canonical {canonicals} != [{canon}]")
            alternates = {l.get("hreflang"): l.get("href") for l in page.link_tags
                          if l.get("rel") == "alternate"}
            expected_alt = {"ar": BASE + ar_path, "en": BASE + en_path,
                            "x-default": BASE + ar_path}
            if alternates != expected_alt:
                errors.append(f"{rel}: hreflang {alternates} != {expected_alt}")
            for prop, want in (("og:type", "website"), ("og:url", canon),
                               ("og:image", OG_IMAGE), ("og:image:width", "640"),
                               ("og:image:height", "640"),
                               ("twitter:card", "summary"),
                               ("twitter:image", OG_IMAGE)):
                if meta.get(prop) != [want]:
                    errors.append(f"{rel}: {prop} {meta.get(prop)} != [{want}]")
            for prop in ("og:site_name", "og:title", "og:description", "og:locale",
                         "og:locale:alternate", "og:image:alt",
                         "twitter:title", "twitter:description", "twitter:image:alt"):
                if not (meta.get(prop) or [""])[0].strip():
                    errors.append(f"{rel}: missing/empty {prop}")
            if not desc.strip():
                errors.append(f"{rel}: empty meta description")
            if "noindex" in " ".join(meta.get("robots", [])):
                errors.append(f"{rel}: indexable page carries noindex")
            if len(page.scripts) != 1:
                errors.append(f"{rel}: expected exactly one JSON-LD block, "
                              f"got {len(page.scripts)}")
            title = page.title.strip()
            if title in seen_titles:
                errors.append(f"{rel}: duplicate title also on {seen_titles[title]}")
            seen_titles[title] = rel
            if desc in seen_descs:
                errors.append(f"{rel}: duplicate description also on {seen_descs[desc]}")
            seen_descs[desc] = rel
        elif rel == "404.html":
            if "noindex" not in " ".join(meta.get("robots", [])):
                errors.append("404.html: must carry meta robots noindex")
            if any(l.get("rel") == "canonical" for l in page.link_tags):
                errors.append("404.html: must not declare a canonical")
        notes.append(f"{rel}: {len(text.encode())} bytes, title={page.title.strip()[:60]!r}")

    # Cross-page fragments (e.g. privacy -> ./#features) checked against target ids.
    for rel in PAGES:
        text = (SITE / rel).read_text(encoding="utf-8")
        for m in re.finditer(r'href="([^"#]*#[^"]+)"', text):
            url = m.group(1)
            if url.startswith("http"):
                continue
            path_part, frag = url.split("#", 1)
            if not path_part:
                continue
            target = (SITE / rel).parent / path_part
            for cand in (target, target.with_suffix(".html"), target / "index.html"):
                # normalize ../ segments lexically
                stack = []
                for p in Path(cand).parts:
                    if p == "..":
                        stack.pop()
                    elif p != ".":
                        stack.append(p)
                norm = Path(*stack)
                try:
                    key = str(norm.relative_to(SITE))
                except ValueError:
                    continue
                if key in ids_by_page:
                    if frag not in ids_by_page[key]:
                        errors.append(f"{rel}: {url} -> #{frag} not in {key}")
                    break

    # --- sitemap.xml + robots.txt ---
    import xml.etree.ElementTree as ET
    ns = {"sm": "http://www.sitemaps.org/schemas/sitemap/0.9",
          "xhtml": "http://www.w3.org/1999/xhtml"}
    try:
        root = ET.parse(SITE / "sitemap.xml").getroot()
        locs, sitemap_alt = [], {}
        for url_el in root.findall("sm:url", ns):
            loc = url_el.findtext("sm:loc", default="", namespaces=ns).strip()
            locs.append(loc)
            sitemap_alt[loc] = {l.get("hreflang"): l.get("href")
                                for l in url_el.findall("xhtml:link", ns)}
        expected_locs = sorted(BASE + p for p, _, _ in SEO.values())
        if sorted(locs) != expected_locs:
            errors.append(f"sitemap.xml: locs {sorted(locs)} != {expected_locs}")
        if len(locs) != len(set(locs)):
            errors.append("sitemap.xml: duplicate <loc>")
        for canon_path, ar_path, en_path in SEO.values():
            want = {"ar": BASE + ar_path, "en": BASE + en_path,
                    "x-default": BASE + ar_path}
            if sitemap_alt.get(BASE + canon_path) != want:
                errors.append(f"sitemap.xml: alternates for {canon_path} "
                              f"{sitemap_alt.get(BASE + canon_path)} != {want}")
        # Every sitemap URL must map to a real page file (cleanUrls rules).
        for loc in locs:
            rel_path = loc[len(BASE):].lstrip("/")
            candidates = [SITE / rel_path, SITE / (rel_path + ".html"),
                          SITE / rel_path / "index.html"]
            if rel_path == "":
                candidates = [SITE / "index.html"]
            if not any(c.exists() for c in candidates):
                errors.append(f"sitemap.xml: {loc} has no page file")
        notes.append(f"sitemap.xml: {len(locs)} urls, all indexable pages")
    except Exception as exc:  # noqa: BLE001
        errors.append(f"sitemap.xml: invalid XML: {exc}")

    robots = (SITE / "robots.txt").read_text(encoding="utf-8")
    if f"Sitemap: {BASE}/sitemap.xml" not in robots:
        errors.append("robots.txt: missing Sitemap line for own domain")
    for line in robots.splitlines():
        if line.strip().lower().startswith("disallow:") and line.split(":", 1)[1].strip():
            errors.append(f"robots.txt: blocks crawling: {line.strip()!r}")
    notes.append("robots.txt: allow-all + sitemap pointer")

    css = (SITE / "styles.css").read_text(encoding="utf-8")
    if "http://" in css or "https://" in css or "@import" in css or "url(" in css:
        errors.append("styles.css: external reference present")
    for token in ("prefers-reduced-motion", "prefers-color-scheme:dark",
                  ":focus-visible", "min-height:44px"):
        if token not in css:
            errors.append(f"styles.css: missing {token}")

    # WCAG contrast: body text & muted & accent links & button & warning, both themes.
    pairs = [
        ("light text/bg", "#12241b", "#fbfaf6"), ("light muted/bg", "#3c5145", "#fbfaf6"),
        ("light accent/bg", "#0a5a36", "#fbfaf6"), ("light on-accent/accent", "#ffffff", "#0a5a36"),
        ("light warn", "#5c4300", "#fff6e0"),
        ("dark text/bg", "#eef6f0", "#0d1712"), ("dark muted/bg", "#c2d6c8", "#0d1712"),
        ("dark accent/bg", "#8fe0b2", "#0d1712"), ("dark on-accent/accent", "#0d2b1a", "#8fe0b2"),
        ("dark warn", "#ffe9a8", "#33290d"),
        ("light text/surface", "#12241b", "#ffffff"), ("dark text/surface", "#eef6f0", "#15241b"),
        ("light muted/surface", "#3c5145", "#ffffff"), ("dark muted/surface", "#c2d6c8", "#15241b"),
    ]
    for name, fg, bg in pairs:
        ratio = contrast(fg, bg)
        notes.append(f"contrast {name}: {ratio:.2f}:1")
        if ratio < 4.5:
            errors.append(f"contrast {name} = {ratio:.2f}:1 < 4.5:1 (WCAG AA)")

    try:
        vercel = json.loads((SITE / "vercel.json").read_text(encoding="utf-8"))
        if vercel.get("cleanUrls") is not True:
            errors.append("vercel.json: cleanUrls must be true for /privacy style links")
        headers = str(vercel)
        for token in ("Content-Security-Policy", "script-src 'none'",
                      "X-Content-Type-Options", "Referrer-Policy"):
            if token not in headers:
                errors.append(f"vercel.json: missing {token}")
    except Exception as exc:  # noqa: BLE001
        errors.append(f"vercel.json: invalid JSON: {exc}")

    for note in notes:
        print(" ", note)
    if errors:
        print(f"\nFAIL ({len(errors)}):")
        for e in errors:
            print(" -", e)
        return 1
    print(f"\nOK: {len(PAGES)} pages, links, honesty phrases, no tracking, contrast AA.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
