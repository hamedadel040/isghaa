#!/usr/bin/env python3
"""Local checks for the Isghaa static site. Stdlib only, no network.

Run:  python3 site/tests/check_site.py
Checks: doctype/lang/dir/title/meta, single h1, heading order, unique ids,
img alt, internal links resolve (Vercel cleanUrls aware), the only external
link is the project GitHub repo, no <script>/external resources/tracking,
required honesty phrases, forbidden claims, and WCAG contrast of the palette.
"""
import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

SITE = Path(__file__).resolve().parent.parent
PAGES = {
    "index.html": ("ar", "rtl"),
    "privacy.html": ("ar", "rtl"),
    "terms.html": ("ar", "rtl"),
    "en/index.html": ("en", "ltr"),
    "en/privacy.html": ("en", "ltr"),
    "en/terms.html": ("en", "ltr"),
    "404.html": ("ar", "rtl"),
}
GITHUB = "https://github.com/hamedadel040/isghaa"
REQUIRED = {
    "index.html": ["حفص فقط", "مؤقت", "قريبًا", "AGPL-3.0-or-later", GITHUB,
                   "لا اعتماد", "غير مفعّل"],
    "en/index.html": ["Hafs", "temporary", "coming soon", "AGPL-3.0-or-later",
                      GITHUB, "No documented scholarly approval", "not enabled"],
    "privacy.html": ["مسودة قبل الإطلاق", "بلا ملفات تعريف ارتباط"],
    "en/privacy.html": ["Pre-launch draft", "no cookies"],
    "terms.html": ["مسودة قبل الإطلاق", "حفص فقط"],
    "en/terms.html": ["Pre-launch draft", "Hafs-only"],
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

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.tags.append(tag)
        if tag == "html":
            self.html_attrs = a
        if tag == "meta":
            self.metas.append(a)
        if tag == "title":
            self._in_title = True
        if "id" in a:
            self.ids.append(a["id"])
        if re.fullmatch(r"h[1-6]", tag):
            self.headings.append(int(tag[1]))
        for key in ("href", "src"):
            if key in a:
                self.links.append((tag, key, a[key]))
        if tag == "img":
            self.imgs.append(a)

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_title:
            self.title += data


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
        if "script" in page.tags or "form" in page.tags or "iframe" in page.tags:
            errors.append(f"{rel}: script/form/iframe present (site must have none)")
        for img in page.imgs:
            if "alt" not in img:
                errors.append(f"{rel}: img without alt: {img}")
            if "width" not in img or "height" not in img:
                errors.append(f"{rel}: img without width/height: {img}")
        for tag, key, url in page.links:
            kind, extra = resolve(rel, url)
            if kind == "external":
                if url != GITHUB:
                    errors.append(f"{rel}: unexpected external {key}={url}")
                if tag != "a":
                    errors.append(f"{rel}: external resource loaded via <{tag}> {url}")
            elif kind == "missing":
                errors.append(f"{rel}: broken internal link {url}")
            elif kind == "fragment" and extra and extra not in page.ids:
                errors.append(f"{rel}: fragment #{extra} has no matching id")
        for phrase in REQUIRED.get(rel, []):
            if phrase not in text:
                errors.append(f"{rel}: required phrase missing: {phrase!r}")
        lowered = text.lower()
        for phrase in FORBIDDEN:
            if phrase.lower() in lowered:
                errors.append(f"{rel}: forbidden claim/tracker present: {phrase!r}")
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

    import json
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
