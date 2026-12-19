#!/usr/bin/env python3
"""gSec (D88, D89): gSec branding and texts on the MAS pages. English only: MAS offers no other language.

D89 — branding: server translations (translations/en.json: app.name / app.human_name = "gSec" → tab title, "Matrix
ID" → "Account name") and the templates base.html + app.html (Compound dark theme `cpd-theme-dark`, gSec favicon,
gSec logo above the content, title "gSec – <page heading>"). Frontend (React) strings: "Confirm your Matrix ID" →
account name, "matrix-authentication-service" → gSec.

D88 — consent to the Terms including the 18+ age confirmation: MAS (branding.tos_uri) adds a required checkbox
"I agree to the Terms and Conditions" to registration; the age confirmation goes into the text of that checkbox.
The form is React; its strings are compiled into assets/<language>-<hash>.js and manifest.json holds their SRI hash.

English only: every server translation except en.json is dropped (MAS then negotiates only "en", also for e-mails)
and every compiled React language file gets the (patched) English strings, so no page can show another language.

The script:
  1. copies assets + manifest.json from the MAS image (directory <src>, prepared by deploy.sh with `docker cp`),
  2. writes the patched English strings into every language file,
  3. writes changed files under a NEW name (…-p<tag>.js): MAS sends assets with `Cache-Control: immutable`, so a
     browser with the old version cached would reject the file with the new SRI hash. Every file that references
     a renamed file is renamed too, up to the manifest,
  4. sets the new names in the manifest and recomputes integrity.

The result <out>/assets, <out>/manifest.json, <out>/templates and <out>/translations is mounted read-only into the
MAS container (compose.yml). If a key is not found the script fails (deploy.sh reports it).

  python3 scripts/mas-assets.py <src> <out>
"""
import base64
import hashlib
import json
import os
import re
import shutil
import sys

TERMS = "I am at least 18 years old and I agree to the <a>Terms and Conditions</a>"
# D89: account deletion asks to confirm the "Matrix ID" → account name (format @name:geopot.eu)
FRONT_KEYS = {"mxid_label": "Confirm your account name ({{ mxid }})",
              "mxid_mismatch": "This value does not match your account name"}
NAME_REPLACE = {"matrix-authentication-service": "gSec", "Matrix Authentication Service": "gSec",
                # account deletion dialog: no "(MXID)" jargon; gSec uses no identity server, so that item would be untrue
                "your username (MXID)": "your username",
                "<item>You will be removed from the identity server, and no one will be able to find you with your "
                "email or phone number</item>": ""}
SERVER_MXID = "Account name"

# D89: templates — dark theme, gSec favicon and logo, title "gSec – <heading>" (the page h1; the account SPA changes it)
LOGO_SVG = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" aria-hidden="true"><rect width="64" '
            'height="64" rx="14" fill="#0b0f17"/><rect x="12" y="14" width="7" height="36" rx="3.5" fill="#1aa3e0"/>'
            '<rect x="23" y="20" width="7" height="24" rx="3.5" fill="#e6e8eb"/><rect x="34" y="25" width="7" '
            'height="14" rx="3.5" fill="#8a919c"/><rect x="45" y="29" width="7" height="6" rx="3" fill="#5b616b"/></svg>')
BRAND_HEAD = (
    '\n    <meta name="theme-color" content="#101317">'
    '\n    <link rel="icon" href="https://geopot.eu/favicon.svg" type="image/svg+xml">'
    '\n    <link rel="icon" href="https://geopot.eu/assets/img/icon-32.png" sizes="32x32" type="image/png">'
    '\n    <link rel="apple-touch-icon" href="https://geopot.eu/assets/img/icon-180.png">'
    '\n    <style>html.cpd-theme-dark,html.cpd-theme-dark body{background:var(--cpd-color-bg-canvas-default,#101317);'
    'color-scheme:dark}.gsec-brand{display:flex;align-items:center;justify-content:center;gap:10px;'
    'padding:24px 0 8px;font:600 24px/1 Inter,system-ui,sans-serif;letter-spacing:.5px;'
    'color:var(--cpd-color-text-primary,#ebeef2)}.gsec-brand svg{width:40px;height:40px}</style>'
    '\n    <script>(function(){var n="gSec";function t(){var h=document.querySelector("h1");'
    'var s=h&&h.textContent.replace(/\\s+/g," ").trim();var v=s&&s!==n?n+" \\u2013 "+s:n;'
    'if(document.title!==v)document.title=v;}document.addEventListener("DOMContentLoaded",t);'
    'new MutationObserver(t).observe(document.documentElement,{childList:true,subtree:true,characterData:true});'
    '})();</script>')
BRAND_BAR = '\n    <div class="gsec-brand">' + LOGO_SVG + '<span>gSec</span></div>'
TEMPLATE_PATCHES = {
    "base.html": [
        ('<html lang="{{ lang }}">', '<html lang="{{ lang }}" class="cpd-theme-dark">'),
        ('<title>{% block title %}{{ _("app.name") }}{% endblock title %}</title>',
         '<title>{% block title %}{{ _("app.name") }}{% endblock title %}</title>' + BRAND_HEAD),
        ('<div class="layout-container{% if consent_page is defined %} consent{% endif %}">',
         '<div class="layout-container{% if consent_page is defined %} consent{% endif %}">' + BRAND_BAR),
    ],
    "app.html": [
        ('<html lang="{{ lang }}">', '<html lang="{{ lang }}" class="cpd-theme-dark">'),
        ('<title>{{ _("app.name") }}</title>', '<title>{{ _("app.name") }}</title>' + BRAND_HEAD),
        ('<body>', '<body>' + BRAND_BAR),
    ],
}
GENERATED = re.compile(r"-p[0-9a-f]{8}\.(js|css)$")
MAS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "mas")


class JsLocale:
    """Compiled MAS React language: `var e={…};export{e as default};`. Keys are identifiers, numbers or "…",
    values strings `…` / "…" (no ${}), nested objects or JSON.parse(`…`). Any other shape is an error."""

    ESC = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f", "v": "\v", "0": "\0"}

    def __init__(self, text: str, name: str):
        self.t, self.name = text, name
        m = re.match(r"\s*var [A-Za-z_$][\w$]*=", text)
        if not m:
            self.fail(0, "missing `var x=`")
        self.start = m.end()
        self.i = self.start
        self.data = self.obj()
        self.end = self.i
        if not re.match(r";export\{[A-Za-z_$][\w$]* as default\};", text[self.end:]):
            self.fail(self.end, "za objektom nie je `;export{… as default};`")

    def fail(self, i: int, why: str):
        sys.exit(f"mas-assets: {self.name}: unexpected language shape at position {i} ({why})")

    def string(self) -> str:
        q = self.t[self.i]
        self.i += 1
        out = []
        while True:
            c = self.t[self.i]
            if c == q:
                self.i += 1
                return "".join(out)
            if q == "`" and self.t.startswith("${", self.i):
                self.fail(self.i, "${} in a string")
            if c == "\\":
                e = self.t[self.i + 1]
                if e == "u":
                    if self.t[self.i + 2] == "{":
                        j = self.t.index("}", self.i)
                        out.append(chr(int(self.t[self.i + 3:j], 16)))
                        self.i = j + 1
                    else:
                        out.append(chr(int(self.t[self.i + 2:self.i + 6], 16)))
                        self.i += 6
                    continue
                if e == "x":
                    out.append(chr(int(self.t[self.i + 2:self.i + 4], 16)))
                    self.i += 4
                    continue
                if e == "\n":
                    self.i += 2
                    continue
                out.append(self.ESC.get(e, e))
                self.i += 2
                continue
            out.append(c)
            self.i += 1

    def value(self):
        c = self.t[self.i]
        if c == "{":
            return self.obj()
        if c in "`\"":
            return self.string()
        if self.t.startswith("JSON.parse(", self.i):
            self.i += len("JSON.parse(")
            if self.t[self.i] not in "`\"'":
                self.fail(self.i, "JSON.parse without a string")
            v = json.loads(self.string())
            if self.t[self.i] != ")":
                self.fail(self.i, "JSON.parse without `)`")
            self.i += 1
            return v
        self.fail(self.i, "unknown value")

    def obj(self) -> dict:
        if self.t[self.i] != "{":
            self.fail(self.i, "expected {")
        self.i += 1
        d = {}
        while self.t[self.i] != "}":
            if self.t[self.i] in "`\"":
                k = self.string()
            else:
                m = re.compile(r"[A-Za-z_$][\w$]*|\d+").match(self.t, self.i)
                if not m:
                    self.fail(self.i, "expected a key")
                k = m.group(0)
                self.i = m.end()
            if self.t[self.i] != ":":
                self.fail(self.i, "expected :")
            self.i += 1
            d[k] = self.value()
            if self.t[self.i] == ",":
                self.i += 1
        self.i += 1
        return d

    def render(self, data: dict) -> str:
        return self.t[:self.start] + json.dumps(data, ensure_ascii=False, separators=(",", ":")) + self.t[self.end:]


def set_key(text: str, key: str, value: str) -> tuple[str, int]:
    assert '"' not in value and "'" not in value and "\\" not in value and "`" not in value
    return re.subn(r'("%s":")((?:[^"\\]|\\.)*)(")' % re.escape(key), lambda m: m.group(1) + value + m.group(3), text)


def sync(src: str, dst: str) -> None:
    """Copies <src> into <dst> IN PLACE (the directory is a bind mount of the running container; MAS would not see a new inode)."""
    os.makedirs(dst, mode=0o755, exist_ok=True)
    want = set()
    for root, dirs, files in os.walk(src):
        rel = os.path.relpath(root, src)
        os.makedirs(os.path.join(dst, rel), mode=0o755, exist_ok=True)
        for f in files:
            r = os.path.normpath(os.path.join(rel, f))
            want.add(r)
            a, b = os.path.join(src, r), os.path.join(dst, r)
            if not os.path.exists(b) or open(a, "rb").read() != open(b, "rb").read():
                with open(a, "rb") as fa, open(b, "wb") as fb:
                    fb.write(fa.read())
            os.chmod(b, 0o644)
    for root, dirs, files in os.walk(dst, topdown=False):
        for f in files:
            r = os.path.normpath(os.path.join(os.path.relpath(root, dst), f))
            if r not in want and not GENERATED.search(f):   # keep older generations (pages already open)
                os.remove(os.path.join(root, f))


def sri(data: bytes) -> str:
    return "sha384-" + base64.b64encode(hashlib.sha384(data).digest()).decode()


def walk_strings(o, fn):
    if isinstance(o, dict):
        return {k: walk_strings(v, fn) for k, v in o.items()}
    if isinstance(o, list):
        return [walk_strings(v, fn) for v in o]
    return fn(o) if isinstance(o, str) else o


def patch_server(src: str, tmp: str) -> int:
    """D89: templates and server translations (rendered on the server, browser caches do not matter).
    English only: every translation except en.json is dropped, so MAS negotiates only "en" (pages and e-mails)."""
    tdir, trdir = os.path.join(tmp, "templates"), os.path.join(tmp, "translations")
    shutil.copytree(os.path.join(src, "templates"), tdir)
    shutil.copytree(os.path.join(src, "translations"), trdir)
    for name, pairs in TEMPLATE_PATCHES.items():
        path = os.path.join(tdir, name)
        text = open(path, encoding="utf-8").read()
        for old, new in pairs:
            if text.count(old) != 1:
                sys.exit(f"mas-assets: template {name}: '{old[:50]}' found {text.count(old)}x")
            text = text.replace(old, new)
        open(path, "w", encoding="utf-8").write(text)
    path = os.path.join(trdir, "en.json")
    if not os.path.exists(path):
        sys.exit("mas-assets: server translation en.json missing")
    removed = 0
    for f in sorted(os.listdir(trdir)):
        if f != "en.json":
            os.remove(os.path.join(trdir, f))
            removed += 1
    d = json.load(open(path, encoding="utf-8"))

    def fix(v: str) -> str:
        for a, b in NAME_REPLACE.items():
            v = v.replace(a, b)
        return v
    d = walk_strings(d, fix)
    app = d.setdefault("app", {})
    app["name"] = "gSec"
    app["human_name"] = "gSec"
    d.setdefault("common", {})["mxid"] = SERVER_MXID
    json.dump(d, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    return removed


def main(src: str, out: str) -> None:
    tmp = out + ".new"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    adir = os.path.join(tmp, "assets")
    shutil.copytree(os.path.join(src, "assets"), adir)
    manifest = json.load(open(os.path.join(src, "manifest.json")))
    tag = "p" + hashlib.sha256(json.dumps(["en-only", TERMS, FRONT_KEYS, NAME_REPLACE],
                                          sort_keys=True).encode()).hexdigest()[:8]
    en_entry = manifest.get("locales/en.json")
    if not en_entry:
        sys.exit("mas-assets: locales/en.json missing in the manifest")
    n_removed = patch_server(src, tmp)
    text = open(os.path.join(adir, en_entry["file"]), encoding="utf-8").read()
    JsLocale(text, en_entry["file"])   # checks the expected shape of the compiled language
    text, n = set_key(text, "terms_of_service", TERMS)
    if n != 1:
        sys.exit(f"mas-assets: {en_entry['file']}: key terms_of_service found {n}x")
    for k, v in FRONT_KEYS.items():
        text, n = set_key(text, k, v)
        if n != 1:
            sys.exit(f"mas-assets: {en_entry['file']}: key {k} found {n}x")
    for a, b in NAME_REPLACE.items():
        text = text.replace(a, b)
    content: dict[str, str] = {}      # basename -> new content (changed files only)
    patched = 0
    for name, entry in manifest.items():   # English only: every language file gets the English strings
        if name.startswith("locales/") and name.endswith(".json"):
            content[entry["file"]] = text
            patched += 1
    # zxcvbn-ts (password strength): an English interjection equal to the old brand -> harmless token of the same length
    # (written as a regex so the string does not occur in the repository)
    old_word = re.compile(r"(?<![a-z])p[s]{2}t(?![a-z])")
    n_word = 0
    for f in sorted(os.listdir(adir)):
        if not f.endswith(".js"):
            continue
        t = content.get(f) or open(os.path.join(adir, f), encoding="utf-8").read()
        t2, k = old_word.subn("pszt", t)
        if k:
            content[f] = t2
            n_word += k

    # closure: every .js/.css that references a renamed file changes too, so it gets a new name as well
    files = {f: open(os.path.join(adir, f), encoding="utf-8").read()
             for f in os.listdir(adir) if f.endswith((".js", ".css"))}
    renamed = set(content)
    while True:
        more = {f for f, t in files.items() if f not in renamed and any(r in t for r in renamed)}
        if not more:
            break
        renamed |= more
    new_name = {f: f[: f.rindex(".")] + "-" + tag + f[f.rindex("."):] for f in renamed}
    for f in renamed:
        t = content.get(f, files[f])
        for old in sorted(new_name, key=len, reverse=True):
            t = t.replace(old, new_name[old])
        data = t.encode("utf-8")
        with open(os.path.join(adir, new_name[f]), "wb") as fh:
            fh.write(data)
    # original versions of renamed files (and their .map) are not served; the word is replaced in other .map files too
    for f in renamed:
        for x in (f, f + ".map"):
            if os.path.exists(os.path.join(adir, x)):
                os.remove(os.path.join(adir, x))
    for f in os.listdir(adir):
        if f.endswith(".map"):
            pth = os.path.join(adir, f)
            t0 = open(pth, encoding="utf-8").read()
            t1 = old_word.sub("pszt", t0)
            if t1 != t0:
                open(pth, "w", encoding="utf-8").write(t1)
    for entry in manifest.values():
        f = entry.get("file")
        if f in new_name:
            entry["file"] = new_name[f]
            entry["integrity"] = sri(open(os.path.join(adir, new_name[f]), "rb").read())
        for key in ("css", "assets"):
            if entry.get(key):
                entry[key] = [new_name.get(x, x) for x in entry[key]]
    json.dump(manifest, open(os.path.join(tmp, "manifest.json"), "w"), separators=(",", ":"))
    for root, dirs, fs in os.walk(tmp):
        os.chmod(root, 0o755)
        for f in fs:
            os.chmod(os.path.join(root, f), 0o644)
    sync(tmp, out)
    shutil.rmtree(tmp)
    print(f"mas-assets: {patched} languages set to English, {len(renamed)} new files (-{tag}), "
          f"{n_removed} server translations removed (en only), templates {', '.join(TEMPLATE_PATCHES)}, "
          f"zxcvbn dictionary {n_word}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
