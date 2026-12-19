#!/usr/bin/env python3
"""gSec / geopot: vyhľadávače nesmú nič indexovať (SEO_NOINDEX=1 v .env, predvolené zapnuté).

   python3 geopot/seo-noindex.py <data/config>

Upraví vyrenderované vhosty data/config/nginx/*.conf (gsec.conf, www.conf), teda všetky domény
geopot.eu, www, chat, app aj call:
  - v každom bloku server:
      - location = /robots.txt s „User-agent: *“ a „Disallow: /“ (bez sitemap);
      - pôvodné robots bloky z šablón odstráni;
      - exact match má prednosť pred statickým www/robots.txt;
  - X-Robots-Tag "noindex, nofollow, noarchive" always:
      - na úrovni servera;
      - v každom bloku, ktorý má vlastné add_header (nginx add_header nededí, keď ho blok definuje sám);
      - existujúce X-Robots-Tag nahradí touto hodnotou.
Idempotentné. Spúšťa ho deploy.sh po edge-nginx.py; pri SEO_NOINDEX=0 sa nespustí a ostanú šablóny bez zmeny.
Pred ostrým spustením webu: SEO_NOINDEX=0 v .env a ./deploy.sh (docs/geopot/NASADENIE.md).
"""
import glob
import os
import re
import sys

VALUE = "noindex, nofollow, noarchive"
HDR = f'add_header X-Robots-Tag "{VALUE}" always;  # SEO_NOINDEX'
HDR_R = HDR + ':r'  # nahradený pôvodný X-Robots-Tag zo šablóny (ostáva na mieste)
ROBOTS = ('location = /robots.txt {  # SEO_NOINDEX\n'
          '        default_type text/plain;\n'
          '        add_header Cache-Control "no-cache" always;\n'
          '        add_header X-Content-Type-Options "nosniff" always;\n'
          f'        add_header X-Robots-Tag "{VALUE}" always;\n'
          '        return 200 "User-agent: *\\nDisallow: /\\n";\n'
          '    }')


class Block:
    def __init__(self, head, hstart, open_, parent):
        self.head, self.hstart, self.open, self.parent = head, hstart, open_, parent
        self.close = None
        self.children, self.directives = [], []  # directives: (start, end, text) priamo v bloku


def parse(text):
    root = Block("", 0, -1, None)
    cur, i, n, stmt = root, 0, len(text), 0
    while i < n:
        c = text[i]
        if c == "#":
            j = text.find("\n", i)
            i = n if j < 0 else j
            if text[stmt:i].strip().startswith("#"):
                stmt = i
            continue
        if c in "\"'":
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if text[j] == "\\" else 1
            i = j + 1
            continue
        if c == "{":
            raw = text[stmt:i]
            b = Block(raw.strip(), stmt + len(raw) - len(raw.lstrip()), i, cur)
            cur.children.append(b)
            cur = b
            stmt = i + 1
        elif c == "}":
            cur.close = i
            cur = cur.parent
            stmt = i + 1
        elif c == ";":
            cur.directives.append((stmt, i + 1, text[stmt:i + 1].strip()))
            stmt = i + 1
        i += 1
    if cur is not root:
        raise SystemExit("seo-noindex: neuzavretý blok")
    return root


def indent_at(text, pos):
    ls = text.rfind("\n", 0, pos) + 1
    return re.match(r"[ \t]*", text[ls:]).group(0)


def head_clean(h):
    return re.sub(r"#[^\n]*", "", h).strip()


def process(text):
    edits = []  # (start, end, replacement)

    def walk(b, in_server):
        for (s, e, d) in b.directives:
            if re.match(r"add_header\s+X-Robots-Tag\b", d, re.I) and "SEO_NOINDEX" not in text[e:text.find("\n", e)]:
                edits.append((s + (len(text[s:e]) - len(text[s:e].lstrip())), e, HDR_R))
        has_add = any(d.startswith("add_header") for (_, _, d) in b.directives)
        has_ours = any(re.match(r"add_header\s+X-Robots-Tag\b", d, re.I) for (_, _, d) in b.directives)
        if in_server and has_add and not has_ours:
            single = "\n" not in text[b.open:b.close]
            ind = indent_at(text, b.hstart) + "    "
            edits.append((b.open + 1, b.open + 1, f" {HDR}" if single else f"\n{ind}{HDR}"))
        for ch in b.children:
            walk(ch, in_server)

    for srv in parse(text).children:
        if not head_clean(srv.head).startswith("server"):
            continue
        ind = indent_at(text, srv.hstart) + "    "
        for ch in srv.children:
            if re.fullmatch(r"location\s*=\s*/robots\.txt", head_clean(ch.head)):
                ls = text.rfind("\n", 0, ch.hstart) + 1
                edits.append((ls, ch.close + 1 + (1 if text[ch.close + 1:ch.close + 2] == "\n" else 0), ""))
        srv_ours = any(re.match(r"add_header\s+X-Robots-Tag\b", d, re.I) for (_, _, d) in srv.directives)
        ins = f"\n{ind}{ROBOTS}"
        if not srv_ours:
            ins = f"\n{ind}{HDR}" + ins
        edits.append((srv.open + 1, srv.open + 1, ins))
        # server samotný: len X-Robots-Tag riadky nahradiť; vnorené bloky s add_header doplniť
        for (s, e, d) in srv.directives:
            if re.match(r"add_header\s+X-Robots-Tag\b", d, re.I) and "SEO_NOINDEX" not in text[e:text.find("\n", e)]:
                edits.append((s + (len(text[s:e]) - len(text[s:e].lstrip())), e, HDR_R))
        for ch in srv.children:
            if re.fullmatch(r"location\s*=\s*/robots\.txt", head_clean(ch.head)):
                continue
            walk(ch, True)
    # bez prekrytí, od konca
    edits.sort(key=lambda x: (x[0], x[1]))
    for a, b2 in zip(edits, edits[1:]):
        if b2[0] < a[1]:
            raise SystemExit("seo-noindex: prekrývajúce sa úpravy")
    for s, e, r in reversed(edits):
        text = text[:s] + r + text[e:]
    return text


def strip_ours(text):
    """Idempotencia: odstráni predchádzajúci výstup tohto skriptu."""
    text = re.sub(r"\n[ \t]*location = /robots\.txt \{  # SEO_NOINDEX\n.*?\n[ \t]*\}", "", text, flags=re.S)
    text = re.sub(r"[ \t]*" + re.escape(HDR) + r"\n", "", text)
    text = re.sub(r"\{ " + re.escape(HDR) + r"(?!:r)", "{", text)
    return text


def main():
    cfg = sys.argv[1]
    files = sorted(glob.glob(os.path.join(cfg, "nginx", "*.conf")))
    if not files:
        raise SystemExit("seo-noindex: žiadne vhosty v " + cfg)
    for f in files:
        src = open(f, encoding="utf-8").read()
        out = process(strip_ours(src))
        if out != src:
            # na mieste (bind mount, rovnaký inode — viď render() v deploy.sh)
            with open(f, "r+", encoding="utf-8") as fh:
                fh.seek(0)
                fh.write(out)
                fh.truncate()
        print(f"seo-noindex: {os.path.basename(f)} OK")


if __name__ == "__main__":
    main()
