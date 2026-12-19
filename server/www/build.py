#!/usr/bin/env python3
"""gSec / geopot.eu — writes the home page index.html (English; template and texts in home.py), 404, the legal
pages and the documentation. English only: there are no Slovak pages; old /sk/, /en/ and /docs/sk/ URLs are 301
redirects in nginx (templates/nginx/www.conf).

    python3 server/www/build.py              # everything (including docs from docs/site)
    python3 server/www/build.py --home-only  # home page only

The site is static, without external resources (fonts, images, CSS and JS are served by our own server), without
cookies and analytics. Home page: Geopot OS, gSec chat, LoRa/gSecCore, encryption, offer, sign-in and download
(home.py, web.css). Texts only true (content encrypted between devices; the server sees metadata; no anonymity) — D82.
"""
import html
import os

from legal import OPERATOR, PAGES

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.environ.get("SITE", "https://geopot.eu")
DOWNLOAD = os.environ.get("DOWNLOAD", "https://app.geopot.eu/download/")
LOGIN = os.environ.get("LOGIN", "https://app.geopot.eu/")
# D118: official store badges in assets/badges (README there), App Store first (Apple rules), Google Play the same size
APP_STORE = "https://apps.apple.com/app/id6836805351"
GOOGLE_PLAY = "https://play.google.com/store/apps/details?id=eu.geopot.gsec"
# Stores: until the app is in the stores, the badges are inactive with a "Coming soon" label (no links).
STORES_LIVE = False
CSS_V = "2702"  # site.css version in links (assets are cached for 1 day); bump on every site.css change

# NOINDEX: while the site is not launched it must not be indexed. True = <meta name="robots" content="noindex, nofollow">
# on every HTML page (home, docs, legal, 404) and robots.txt "Disallow: /". At launch switch to False and run
# build.py (also with --home-only): the tags are removed and ROBOTS_LIVE is written.
NOINDEX = True
NOINDEX_TAG = '<meta name="robots" content="noindex, nofollow"><!--noindex-->'
ROBOTS_NOINDEX = "User-agent: *\nDisallow: /\n"
ROBOTS_LIVE = "User-agent: *\nAllow: /\nSitemap: https://geopot.eu/sitemap.xml\n"


def apply_noindex(root):
    """Inserts or removes NOINDEX_TAG in every .html under root and writes robots.txt. Idempotent."""
    n = 0
    for d, _, files in os.walk(root):
        for fn in files:
            if not fn.endswith(".html"):
                continue
            path = os.path.join(d, fn)
            src = open(path, encoding="utf-8").read()
            out = src.replace(NOINDEX_TAG + "\n", "").replace(NOINDEX_TAG, "")
            if NOINDEX:
                out = out.replace('<meta charset="utf-8">', '<meta charset="utf-8">\n' + NOINDEX_TAG, 1)
            if out != src:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(out)
                n += 1
    with open(os.path.join(root, "robots.txt"), "w", encoding="utf-8") as f:
        f.write(ROBOTS_NOINDEX if NOINDEX else ROBOTS_LIVE)
    print(f"noindex={'on' if NOINDEX else 'off'}: {n} HTML files changed, robots.txt written")


import home  # geopot.eu home page (Geopot OS, gSec, gSecCore) — texts and template in home.py

# /docs/ — the documentation is English only: /docs/en/ (nginx answers /docs/ with a 301; this file is the fallback)
DOCS_ROOT = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>gSec documentation</title>
<meta http-equiv="refresh" content="0; url=/docs/en/">
<link rel="canonical" href="{SITE}/docs/en/">
<meta name="color-scheme" content="dark">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/site.css?v=__CSS_V__">
</head>
<body>
<main class="wrap final solo">
<img class="solo-logo" src="/assets/logo.svg" alt="gSec" width="72" height="72">
<div class="cta"><a class="btn primary" href="/docs/en/">gSec documentation</a></div>
</main>
</body>
</html>
'''

# 404: link to the home page
NOT_FOUND = f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Page not found · gSec</title>
<meta name="robots" content="noindex">
<meta name="color-scheme" content="dark">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/site.css?v={CSS_V}">
</head>
<body>
<main class="wrap final solo">
<img class="solo-logo" src="/assets/logo.svg" alt="gSec" width="72" height="72">
<p class="sub">This page does not exist.</p>
<div class="cta"><a class="btn primary" href="/">Go to geopot.eu</a></div>
</main>
</body>
</html>
'''
DOCS_ROOT = DOCS_ROOT.replace('__CSS_V__', CSS_V).replace('{SITE}', SITE)

LEGAL_NAV = [("privacy", "Privacy"), ("terms", "Terms"), ("delete-account", "Delete account"),
             ("support", "Help & contact")]


def legal_page(slug):
    """Legal page (English only, one URL that store forms and the apps link to)."""
    e = html.escape
    en = PAGES[slug]["en"]
    nav = "".join(f'<a href="/{s}"{" aria-current=\"page\"" if s == slug else ""}>{e(a)}</a>' for s, a in LEGAL_NAV)
    title = f"{en['title']} · gSec"
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(title)}</title>
<meta name="description" content="{e(en['desc'])}">
<meta name="theme-color" content="#0b0f17">
<meta name="color-scheme" content="dark">
<link rel="canonical" href="{SITE}/{slug}">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="icon" href="/assets/img/icon-32.png" sizes="32x32" type="image/png">
<link rel="stylesheet" href="/assets/site.css?v={CSS_V}">
</head>
<body class="doc">
<header class="doc-head"><a class="doc-logo" href="/"><img src="/assets/logo.svg" alt="" width="32" height="32">gSec</a></header>
<nav class="doc-nav" aria-label="Legal">{nav}</nav>
<main>
<section id="en" lang="en">
<h1>{e(en['title'])}</h1>
{en['body'].strip()}
</section>
</main>
<footer class="doc-foot">{e(OPERATOR['name'])} · <a href="mailto:{OPERATOR['email']}">{OPERATOR['email']}</a> · <a href="/docs/en/">Documentation</a> · © 2026 gSec</footer>
</body>
</html>
'''


# ---------------------------------------------------------------------------------------------------------------
# Documentation geopot.eu/docs/en/<slug> (R-2701-UX H). Source: docs/site/en/<slug>.md in the repository root, the
# topic list docs/site/features.json, the changelog from appstore-listing/<version>/WHATS-NEW-en-US.txt (and additions
# in docs/site/changelog/<version>/). Output: www/docs/en/<slug>.html + index.html, www/docs/img/*.png, sitemap.xml.
# On the server (deploy.sh) the docs/site source is missing (only server/ is synced), so the docs are not generated
# there and the committed HTML stays. Locally: python3 server/www/build.py, then commit server/www/docs and sitemap.xml.
# Markdown is a deliberately small subset (no dependencies): ##/###, paragraphs, - lists (nested by 2 spaces), 1. lists,
# **bold**, *italic*, `code`, [link](url), tables, > callout, {{screens}}, {{topics}}, {{changelog}}.
# No inline styles or scripts (CSP www.conf: style-src 'self', script-src 'self').
import re
import shutil
import struct
import sys
import json

REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
DOCS_SRC = os.environ.get("DOCS_SRC", os.path.join(REPO, "docs", "site"))
DOCS_OUT = os.path.join(HERE, "docs")
SHOT_DIRS = [d for d in (os.environ.get("DOCS_SHOTS"), os.path.join(REPO, "docs", "ux-2701"),
                         os.path.expanduser("~/Developer/gsec/docs/ux-2701")) if d]
SHOT_PLATFORMS = (("android", "Android"), ("web", "Web"))
DOCS_LANGS = ("en",)

DT = {
    "en": {"docs": "Documentation", "docs_title": "gSec documentation", "topics": "Topics", "all": "All topics",
           "prev": "Previous", "next": "Next", "light": "light mode",
           "dark": "dark mode", "shots": "Screenshots", "help": "Help & contact", "privacy": "Privacy",
           "terms": "Terms", "home": "geopot.eu", "version": "Version", "breadcrumb": "Breadcrumb"},
}
WARNINGS = []


def warn(msg):
    if msg not in WARNINGS:
        WARNINGS.append(msg)


def parse_page(path):
    """Front matter (title, summary, screens) + body."""
    text = open(path, encoding="utf-8").read().replace("\r\n", "\n")
    meta = {}
    if text.startswith("---\n"):
        end = text.index("\n---\n", 4)
        for line in text[4:end].splitlines():
            line = line.split("  #", 1)[0]
            if ":" in line:
                k, v = line.split(":", 1)
                meta[k.strip()] = v.strip()
        text = text[end + 5:]
    meta["screens"] = [x.strip() for x in meta.get("screens", "").split(",") if x.strip()]
    return meta, text


def inline(s):
    e = html.escape
    codes = []

    def keep_code(m):
        codes.append(f"<code>{e(m.group(1))}</code>")
        return f"\x00{len(codes) - 1}\x00"
    s = re.sub(r"`([^`]+)`", keep_code, s)
    links = []

    def keep_link(m):
        label, url = m.group(1), m.group(2)
        ext = url.startswith("http") and not url.startswith(SITE)
        rel = ' rel="noopener"' if ext else ""
        links.append(f'<a href="{e(url, quote=True)}"{rel}>{inline(label)}</a>')
        return f"\x01{len(links) - 1}\x01"
    s = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", keep_link, s)
    s = e(s, quote=False)
    s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
    s = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", s)
    s = re.sub(r"\x01(\d+)\x01", lambda m: links[int(m.group(1))], s)
    s = re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], s)
    return s


def slug_id(text, used):
    t = re.sub(r"<[^>]+>", "", text).lower()
    t = t.translate(str.maketrans("áäčďéěíĺľňóôŕřšťúůýž", "aacdeeillnoorrstuuyz"))
    t = re.sub(r"[^a-z0-9]+", "-", t).strip("-") or "s"
    base, n = t, 2
    while t in used:
        t = f"{base}-{n}"
        n += 1
    used.add(t)
    return t


def md_to_html(md, directives):
    """directives: {"screens": html, "topics": html, "changelog": html}"""
    out, para, used = [], [], set()
    lines = md.split("\n")
    i = 0

    def flush():
        if para:
            out.append(f"<p>{inline(' '.join(para))}</p>")
            para.clear()

    def parse_list(i, indent):
        ordered = bool(re.match(r"\s*\d+\.\s", lines[i]))
        tag = "ol" if ordered else "ul"
        items = []
        pat = re.compile(r"^" + " " * indent + (r"\d+\.\s+(.*)$" if ordered else r"-\s+(.*)$"))
        while i < len(lines):
            m = pat.match(lines[i])
            if not m:
                break
            text, i = [m.group(1)], i + 1
            sub = ""
            while i < len(lines) and lines[i].strip():
                ln = lines[i]
                lead = len(ln) - len(ln.lstrip(" "))
                if lead >= indent + 2 and re.match(r"\s*(-|\d+\.)\s", ln):
                    sub_html, i = parse_list(i, lead)
                    sub += sub_html
                elif lead > indent and not sub:
                    text.append(ln.strip())
                    i += 1
                else:
                    break
            items.append(f"<li>{inline(' '.join(text))}{sub}</li>")
        return f"<{tag}>{''.join(items)}</{tag}>", i

    while i < len(lines):
        ln = lines[i]
        st = ln.strip()
        if not st:
            flush()
            i += 1
            continue
        m = re.fullmatch(r"\{\{\s*(\w+)\s*\}\}", st)
        if m:
            flush()
            out.append(directives.get(m.group(1), ""))
            i += 1
            continue
        m = re.match(r"^(#{2,3})\s+(.*)$", st)
        if m:
            flush()
            lvl = len(m.group(1))
            h = inline(m.group(2))
            out.append(f'<h{lvl} id="{slug_id(h, used)}">{h}</h{lvl}>')
            i += 1
            continue
        if re.match(r"^(-|\d+\.)\s", ln):
            flush()
            lst, i = parse_list(i, 0)
            out.append(lst)
            continue
        if st.startswith(">"):
            flush()
            q = []
            while i < len(lines) and lines[i].strip().startswith(">"):
                q.append(lines[i].strip()[1:].strip())
                i += 1
            paras = [p for p in " ".join(x if x else "\n" for x in q).split("\n") if p.strip()]
            out.append('<div class="callout">' + "".join(f"<p>{inline(p.strip())}</p>" for p in paras) + "</div>")
            continue
        if st.startswith("|") and i + 1 < len(lines) and re.match(r"^\|?\s*:?-{2,}", lines[i + 1].strip()):
            flush()
            cells = lambda r: [c.strip() for c in r.strip().strip("|").split("|")]
            head = cells(st)
            i += 2
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                rows.append(cells(lines[i]))
                i += 1
            th = "".join(f'<th scope="col">{inline(c)}</th>' for c in head)
            tb = "".join("<tr>" + "".join((f'<th scope="row">{inline(c)}</th>' if k == 0 else f"<td>{inline(c)}</td>")
                                          for k, c in enumerate(r)) + "</tr>" for r in rows)
            out.append(f'<div class="table"><table><thead><tr>{th}</tr></thead><tbody>{tb}</tbody></table></div>')
            continue
        para.append(st)
        i += 1
    flush()
    return "\n".join(out)


def png_size(path):
    with open(path, "rb") as f:
        head = f.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return struct.unpack(">II", head[16:24])


def screens_html(names, lang):
    """Web/Android screenshots, light and dark mode; existing ones are copied to docs/img, missing ones are skipped."""
    if not names:
        return ""
    t = DT[lang]
    img_dir = os.path.join(DOCS_OUT, "img")
    os.makedirs(img_dir, exist_ok=True)
    figs = []
    for name in names:
        for plat, plat_label in SHOT_PLATFORMS:
            imgs = []
            for theme in ("light", "dark"):
                fname = f"{plat}-{name}-{theme}.png"
                dst = os.path.join(img_dir, fname)
                src = next((os.path.join(d, plat, f"{name}-{theme}-after.png") for d in SHOT_DIRS
                            if os.path.isfile(os.path.join(d, plat, f"{name}-{theme}-after.png"))), None)
                if src:
                    if not os.path.isfile(dst) or open(src, "rb").read() != open(dst, "rb").read():
                        shutil.copyfile(src, dst)
                elif not os.path.isfile(dst):
                    warn(f"screenshot missing (skipped): {plat}/{name}-{theme}-after.png")
                    continue
                size = png_size(dst)
                wh = f' width="{size[0]}" height="{size[1]}"' if size else ""
                alt = f"{plat_label}: {name} ({t[theme]})"
                imgs.append(f'<img src="/docs/img/{fname}" alt="{html.escape(alt)}"{wh} loading="lazy" decoding="async">')
            if imgs:
                cls = "shot phone" if plat == "android" else "shot wide"
                figs.append(f'<figure class="{cls}"><div class="shot-imgs">{"".join(imgs)}</div>'
                            f'<figcaption>{plat_label} · {html.escape(" / ".join(t[x] for x in ("light", "dark")))}</figcaption></figure>')
    if not figs:
        return ""
    return f'<div class="shots" role="group" aria-label="{t["shots"]}">{"".join(figs)}</div>'


def vkey(v):
    return tuple(int(x) for x in re.findall(r"\d+", v))


def changelog_html(lang):
    """Changelog from "What's New" (App Store): appstore-listing/<version>/WHATS-NEW-en-US.txt; versions without a
    store text may have an addition in docs/site/changelog/<version>/ (same file names)."""
    fn = "WHATS-NEW-en-US.txt"
    found = {}
    for base in (os.path.join(DOCS_SRC, "changelog"), os.path.join(REPO, "appstore-listing")):
        if not os.path.isdir(base):
            continue
        for v in os.listdir(base):
            f = os.path.join(base, v, fn)
            if re.fullmatch(r"\d+\.\d+\.\d+", v) and os.path.isfile(f):
                found[v] = f  # appstore-listing (second) wins
    out = []
    for v in sorted(found, key=vkey, reverse=True):
        short = v[:-2] if v.endswith(".0") else v
        body = []
        for p in [p.strip() for p in open(found[v], encoding="utf-8").read().split("\n\n") if p.strip()]:
            m = re.match(r"^([^:.]{2,40}):\s+(.*)$", p, re.S)
            if m:
                body.append(f"<p><strong>{html.escape(m.group(1))}:</strong> {html.escape(m.group(2))}</p>")
            else:
                body.append(f"<p>{html.escape(p)}</p>")
        vid = "v" + v.replace(".", "-")
        out.append(f'<section class="release" id="{vid}"><h2>gSec {html.escape(short)} '
                   f'<span class="ver">({DT[lang]["version"].lower()} {html.escape(v)})</span></h2>{"".join(body)}</section>')
    return "\n".join(out)


def docs_shell(lang, slug, title, desc, body, alt_exists):
    e = html.escape
    t = DT[lang]
    path = f"/docs/{lang}/" + ("" if slug == "index" else slug)
    crumbs = "" if slug == "index" else (f'<nav class="doc-crumbs" aria-label="{t["breadcrumb"]}"><a href="/docs/{lang}/">'
                                         f'{t["docs"]}</a> <span aria-hidden="true">›</span> <span>{e(title)}</span></nav>')
    full_title = f"{title} · gSec" if slug != "index" else t["docs_title"]
    return f'''<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(full_title)}</title>
<meta name="description" content="{e(desc)}">
<meta name="theme-color" content="#0b0f17">
<meta name="color-scheme" content="dark">
<link rel="canonical" href="{SITE}{path}">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="icon" href="/assets/img/icon-32.png" sizes="32x32" type="image/png">
<link rel="apple-touch-icon" href="/assets/img/icon-180.png">
<meta property="og:type" content="article">
<meta property="og:site_name" content="gSec">
<meta property="og:title" content="{e(full_title)}">
<meta property="og:description" content="{e(desc)}">
<meta property="og:url" content="{SITE}{path}">
<meta property="og:image" content="{SITE}/assets/img/og-en.png">
<link rel="stylesheet" href="/assets/site.css?v={CSS_V}">
</head>
<body class="doc docs">
<header class="doc-head"><a class="doc-logo" href="/"><img src="/assets/logo.svg" alt="" width="32" height="32">gSec</a></header>
{crumbs}
<main>
{body}
</main>
<footer class="doc-foot"><a href="/docs/{lang}/">{t["docs"]}</a> · <a href="/support">{t["help"]}</a> · <a href="/privacy">{t["privacy"]}</a> · <a href="/terms">{t["terms"]}</a><br>{e(OPERATOR['name'])} · <a href="mailto:{OPERATOR['email']}">{OPERATOR['email']}</a> · © 2026 gSec</footer>
</body>
</html>
'''


def build_docs():
    if not os.path.isdir(DOCS_SRC):
        print(f"docs: source {DOCS_SRC} missing (server) — the committed www/docs stay", file=sys.stderr)
        return []
    feats = json.load(open(os.path.join(DOCS_SRC, "features.json"), encoding="utf-8"))
    order = feats["pages"]
    pages = {}
    for lang in DOCS_LANGS:
        for slug in order:
            f = os.path.join(DOCS_SRC, lang, f"{slug}.md")
            if os.path.isfile(f):
                pages[(lang, slug)] = parse_page(f)
            else:
                warn(f"page missing: {lang}/{slug}.md")
    written = []
    for lang in DOCS_LANGS:
        d = os.path.join(DOCS_OUT, lang)
        os.makedirs(d, exist_ok=True)
        for old in os.listdir(d):
            if old.endswith(".html"):
                os.remove(os.path.join(d, old))
        t = DT[lang]
        avail = [s for s in order if (lang, s) in pages]
        topics = "".join(f'<li><a href="/docs/{lang}/{s}"><span class="t">{html.escape(pages[(lang, s)][0].get("title", s))}</span>'
                         f'<span class="d">{html.escape(pages[(lang, s)][0].get("summary", ""))}</span></a></li>' for s in avail)
        topics_html = f'<ul class="topics">{topics}</ul>'
        for k, slug in enumerate(avail):
            meta, md = pages[(lang, slug)]
            title = meta.get("title", slug)
            body_md = md_to_html(md, {"screens": screens_html(meta["screens"], lang), "topics": topics_html,
                                      "changelog": changelog_html(lang)})
            prev = avail[k - 1] if k > 0 else None
            nxt = avail[k + 1] if k + 1 < len(avail) else None
            pager = '<nav class="doc-pager" aria-label="' + t["topics"] + '">'
            if prev:
                pager += f'<a class="prev" href="/docs/{lang}/{prev}"><span>{t["prev"]}</span>{html.escape(pages[(lang, prev)][0]["title"])}</a>'
            pager += f'<a class="all" href="/docs/{lang}/">{t["all"]}</a>'
            if nxt:
                pager += f'<a class="next" href="/docs/{lang}/{nxt}"><span>{t["next"]}</span>{html.escape(pages[(lang, nxt)][0]["title"])}</a>'
            pager += "</nav>"
            body = (f'<h1>{html.escape(title)}</h1>\n<p class="meta">{html.escape(meta.get("summary", ""))}</p>\n'
                    f'{body_md}\n{pager}')
            with open(os.path.join(d, f"{slug}.html"), "w", encoding="utf-8") as f:
                f.write(docs_shell(lang, slug, title, meta.get("summary", title), body, True))
            written.append(f"docs/{lang}/{slug}.html")
        # index
        idx = os.path.join(DOCS_SRC, lang, "index.md")
        meta, md = parse_page(idx) if os.path.isfile(idx) else ({"title": t["docs_title"], "summary": ""}, "{{topics}}")
        body = (f'<h1>{html.escape(meta.get("title", t["docs_title"]))}</h1>\n'
                f'<p class="meta">{html.escape(meta.get("summary", ""))}</p>\n'
                + md_to_html(md, {"topics": topics_html, "screens": screens_html(meta["screens"], lang)}))
        with open(os.path.join(d, "index.html"), "w", encoding="utf-8") as f:
            f.write(docs_shell(lang, "index", meta.get("title", t["docs_title"]), meta.get("summary", ""), body, True))
        written.append(f"docs/{lang}/index.html")
    # /docs/ → /docs/en/ (English only); old Slovak output is removed
    shutil.rmtree(os.path.join(DOCS_OUT, "sk"), ignore_errors=True)
    with open(os.path.join(DOCS_OUT, "index.html"), "w", encoding="utf-8") as f:
        f.write(DOCS_ROOT)
    written.append("docs/index.html")
    # sitemap.xml: home page + documentation (English only)
    xs = ['<?xml version="1.0" encoding="UTF-8"?>',
          '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
          f"<url><loc>{SITE}/</loc></url>"]
    for s in [""] + [s for s in order if ("en", s) in pages]:
        xs.append(f"<url><loc>{SITE}/docs/en/{s}</loc></url>")
    xs.append("</urlset>")
    with open(os.path.join(HERE, "sitemap.xml"), "w", encoding="utf-8") as f:
        f.write("\n".join(xs) + "\n")
    written.append("sitemap.xml")
    return written


def write_home():
    """/ = the home page. English only: the old sk/ and en/ redirect copies are removed (nginx answers with a 301)."""
    with open(os.path.join(HERE, "index.html"), "w", encoding="utf-8") as f:
        f.write(home.page(SITE, LOGIN, DOWNLOAD, APP_STORE, GOOGLE_PLAY, STORES_LIVE))
    for code in ("sk", "en"):
        shutil.rmtree(os.path.join(HERE, code), ignore_errors=True)
    home.write_assets(HERE)


if __name__ == "__main__":
    write_home()
    if "--home-only" in sys.argv:  # home page only (/) and its SVG; docs and legal pages are not changed
        print("ok: index.html, assets/img/lora-net.svg")
        apply_noindex(HERE)
        sys.exit(0)
    with open(os.path.join(HERE, "404.html"), "w", encoding="utf-8") as f:
        f.write(NOT_FOUND)
    for slug in PAGES:
        with open(os.path.join(HERE, f"{slug}.html"), "w", encoding="utf-8") as f:
            f.write(legal_page(slug))
    print("ok: index.html, 404.html,", ", ".join(f"{s}.html" for s in PAGES))
    docs = build_docs()
    if docs:
        print(f"ok: {len(docs)} documentation files in {DOCS_OUT} (+ sitemap.xml)")
    for w in WARNINGS:
        print("warning:", w, file=sys.stderr)
    apply_noindex(HERE)
