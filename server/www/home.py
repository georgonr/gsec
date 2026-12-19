"""geopot.eu — home page (Geopot OS, gSec, gSecCore). build.py writes it to index.html (/);
old /sk/ and /en/ URLs are 301 redirects to / (nginx www.conf).

Pravidlá obsahu: žiadne vymyslené čísla, recenzie ani logá zákazníkov; ceny sa neuvádzajú („Contact us for pricing“,
mailto na CONTACT). Názvy presne: gSec, gSec Secure Chat, by gSec, Geopot OS, gSecCore, geopot.eu. Bez inline štýlov
a skriptov (CSP www.conf: style-src 'self', script-src 'self'), bez cookies a analytiky. Fotky: assets/img/CREDITS.md.
"""
import html
import os
import random

WEB_V = "5"  # verzia web.css v odkazoch; zvýšiť pri každej zmene web.css

CONTACT = "info@geopot.eu"
SOURCE = "https://github.com/georgonr/gsec"  # zdrojový kód appiek (AGPL-3.0)

# Rozmery JPEG záloh (šírka, výška) — width/height v <img> proti posunu rozloženia
IMG = {
    "hero-pixel": ((640, 960, 1400), 960, (960, 952)),
    "os-phone": ((960, 1600, 2400), 1600, (1600, 686)),
    "eu-servers": ((960, 1600, 2400), 1600, (1600, 686)),
    "lora-mast": ((960, 1600, 2400), 1600, (1600, 900)),
    "gsec-call": ((600, 900, 1200), 900, (900, 1125)),
    "crypto-pcb": ((960, 1600, 2400), 1600, (1600, 686)),
    "start-aisle": ((960, 1600, 2400), 1600, (1600, 686)),
    "gsec-room": ((360, 540, 820), 540, (540, 1199)),
    "gsec-info": ((360, 540, 820), 540, (540, 1199)),
}

T = {
    "title": "gSec — Geopot OS phones, encrypted chat and LoRa messaging",
    "desc": "Google Pixel phones running Geopot OS, built on GrapheneOS with no Google services. gSec Secure Chat "
            "with end-to-end encryption on servers in the EU. Short LoRa text messages with gSecCore, no network needed.",
    "skip": "Skip to content",
    "nav_label": "Main navigation",
    "menu": "Menu",
    "nav": [("os", "Geopot OS"), ("gsec", "gSec"), ("lora", "LoRa"), ("encryption", "Encryption"),
            ("pricing", "Pricing")],
    "login": "Sign in",
    "home": "gSec home",
    # hero
    "eyebrow": "Geopot OS · gSec · gSecCore",
    "h1": "Secure communication you control.",
    "lead": "Google Pixel phones running Geopot OS, end-to-end encrypted messaging and calls on our own servers in "
            "the EU, and LoRa text messaging for places with no internet or mobile coverage.",
    "cta_offer": "View pricing",
    "params": [("OS", "Geopot OS"), ("Encryption", "End-to-end"), ("Servers", "EU"), ("Radio", "LoRa · gSecCore")],
    "params_label": "At a glance",
    "hud_hero": "Pixel · Geopot OS · boot",
    "hero_alt": "A hand holding a Google Pixel phone in the dark. The screen shows the Geopot OS start-up logo, "
                "with “powered by gSec” below it.",
    "hero_cap": "Illustrative photo: Geopot OS start-up screen.",
    # os
    "os_kicker": "Geopot OS",
    "os_h2": "A Pixel phone without Google services.",
    "os_p": "Geopot OS runs on Google Pixel phones and is built on GrapheneOS, a mobile operating system focused on "
            "security and privacy. Every phone ships fully set up, with gSec Secure Chat preinstalled.",
    "os_specs": [
        ("Hardware", "Google Pixel."),
        ("Based on", "GrapheneOS."),
        ("Google services", "None. The phone is not tied to a Google account."),
        ("Storage", "Encrypted, with keys bound to the phone’s hardware security chip."),
        ("Lost or stolen", "The phone can be wiped remotely."),
        ("Updates", "Delivered from our own servers."),
        ("Preinstalled", "gSec Secure Chat."),
    ],
    "phone_alt": "A hand holding a smartphone in complete darkness. Only the bright screen is lit.",
    "phone_hud": "IMG 02 / Geopot OS · screen",
    "phone_text": "A phone that is not tied to a Google account.",
    # gsec
    "gsec_kicker": "gSec Secure Chat",
    "gsec_h2": "Messages and calls, encrypted end to end.",
    "gsec_p": "gSec is built on the open Matrix protocol and runs on our own servers in the EU. Messages, files and "
              "calls are end-to-end encrypted, so only the people in a conversation can read or hear them.",
    "gsec_feats": [
        ("Our own servers in the EU", "Accounts and encrypted data are stored on our servers in the European Union."),
        ("End-to-end encryption", "Covers messages, files, and voice and video calls."),
        ("Relayed calls", "Calls are routed through our server, so the other person never sees your IP address."),
        ("No phone number", "Sign up with just a username and a password."),
        ("Notifications without Google", "New-message notifications work on phones without Google services."),
        ("Every platform", "Android, iPhone, Windows, Mac and the web."),
    ],
    "dl": "Download for Android & desktop",
    "web": "Open the web app",
    "stores_label": "App stores: coming soon",
    "soon": "Coming soon",
    "store_name": "The app will be listed as “gSec Secure Chat” on the App Store and Google Play.",
    "app_store": "App Store (coming soon)",
    "google_play": "Google Play (coming soon)",
    "app_store_live": "Download on the App Store",
    "google_play_live": "Get it on Google Play",
    "shot_room_alt": "gSec web app: an encrypted group chat in which three team members coordinate work on site.",
    "shot_info_alt": "gSec web app: group details showing the Encrypted label.",
    "shots_cap": "Actual gSec web app screens with a sample conversation.",
    "servers_alt": "Server racks with cabling and small status lights in a dark server room.",
    "servers_hud": "IMG 03 / EU · servers",
    "servers_text": "Accounts and encrypted data stay on our servers in the EU.",
    # lora
    "lora_kicker": "LoRa · gSecCore",
    "lora_h2": "Stay in touch where there is no signal.",
    "lora_p": "gSecCore is our firmware for LoRa radio modules. The module pairs with your phone over Bluetooth and "
              "sends short text messages by radio, with no internet or mobile network required. You write and read "
              "them in the gSec app.",
    "lora_list": ["Our own gSecCore firmware for LoRa modules.", "Compatible with MeshCore networks.",
                  "Pairs with your phone over Bluetooth.", "Short text messages, right in the gSec app."],
    "lora_note": "Range depends on the terrain, the antennas and the number of nodes nearby. LoRa carries short text "
                 "messages only, not calls or files.",
    "lora_alt": "A tall radio mast with antennas against a starry night sky, above trees and houses.",
    "dg_label": "Diagram: a phone running gSec pairs over Bluetooth with a gSecCore module, which sends the message by "
                "LoRa radio through MeshCore network nodes to another module and phone.",
    "dg_phone": "Phone with gSec", "dg_bt": "Bluetooth", "dg_mod": "gSecCore module", "dg_radio": "LoRa radio",
    "dg_mesh": "MeshCore nodes",
    # teams
    "team_kicker": "Companies and teams",
    "team_h2": "Phone, chat and radio in one system.",
    "team_p": "For teams that work outdoors: in the mountains, in forests, on construction sites or on the road. "
              "We set up Geopot OS phones, gSec accounts and LoRa modules running gSecCore around the way your team "
              "works.",
    "call_alt": "A man in a suit and tie on a phone call at a café table, calmly taking notes beside an open laptop.",
    "call_hud": "IMG 04 / gSec · call",
    # crypto
    "pcb_alt": "Close-up of a circuit board with a chip and many small electronic components.",
    "pcb_hud": "IMG 05 / Encryption · device",
    "pcb_text": "Encryption happens on your device, before anything leaves it.",
    "enc_kicker": "Encryption",
    "enc_h2": "How end-to-end encryption works.",
    "steps": [
        ("Keys are created on your device.",
         "Each device generates its own keys. Private keys never reach the server in readable form."),
        ("Content is encrypted on the phone.",
         "Messages, files and calls are encrypted before they leave your device. The server only ever receives "
         "encrypted data."),
        ("Only the participants can decrypt it.",
         "Only the devices of the people in the conversation can decrypt it. The server simply delivers it."),
    ],
    "honest_h3": "What the server can and cannot see",
    "sees_not": "The server cannot see",
    "sees_not_list": ["The content of your messages.", "Files, photos and voice messages.",
                      "The content of voice and video calls."],
    "sees": "The server can see",
    "sees_list": ["Metadata: who communicates with whom, and when.", "The IP addresses of connected devices.",
                  "Account names, group names and member lists.", "Message sizes and timestamps."],
    "enc_note": "End-to-end encryption protects content, not metadata. No system is unbreakable: your security also "
                "depends on how well you protect the phone itself.",
    # offer
    "off_kicker": "Pricing",
    "off_h2": "Choose what fits your needs.",
    "price": "Contact us for pricing",
    "offers": [
        ("Phone with Geopot OS",
         "A Google Pixel with Geopot OS and gSec Secure Chat installed and ready to use.",
         ["Geopot OS, built on GrapheneOS", "No Google services", "Updates from our own servers", "Remote wipe"],
         "Phone with Geopot OS"),
        ("gSec service",
         "End-to-end encrypted chat and calls for all your devices.",
         ["An account on our servers in the EU", "Encrypted messages, files and calls",
          "Android, iPhone, Windows, Mac and web", "No phone number needed"], "gSec service"),
        ("Companies and teams",
         "For teams that need several devices, LoRa modules or a custom setup.",
         ["Geopot OS phones for the whole team", "LoRa modules with gSecCore firmware",
          "Account and device management", "Help with the roll-out"], "Companies and teams"),
    ],
    "price_note": "Tell us what you need and we will get back to you with a quote.",
    # start
    "start_kicker": "Get started",
    "start_h2": "Get started with gSec.",
    "start_p": "Already have an account? Sign in to the web app, or download gSec for Android or desktop.",
    "platforms": "Android · iPhone · Windows · Mac · Web",
    "contact": "Contact",
    "aisle_alt": "A long aisle between rows of server cabinets in a dimly lit data centre.",
    # footer
    "legal_label": "Legal and links",
    "privacy": "Privacy", "terms": "Terms", "docs": "Documentation", "help": "Help",
    "source": "Source code (AGPL)",
    "credits": "Photo credits",
    "tm": "Apple, the Apple logo and App Store are trademarks of Apple Inc., registered in the U.S. and other "
          "countries. Google, Google Pixel, Google Play and the Google Play logo are trademarks of Google LLC. "
          "GrapheneOS is an independent project and is not affiliated with us.",
}


def picture(name, alt, sizes, cls="", lazy=True, suffix=""):
    """<picture> s AVIF a WebP vo viacerých šírkach a JPEG zálohou."""
    widths, jw, (w, h) = IMG[name]
    base = f"/assets/img/{name}{suffix}"
    srcset = lambda ext: ", ".join(f"{base}-{x}.{ext} {x}w" for x in widths)
    load = ' loading="lazy"' if lazy else ' fetchpriority="high"'
    c = f' class="{cls}"' if cls else ""
    return (f'<picture{c}><source type="image/avif" srcset="{srcset("avif")}" sizes="{sizes}">'
            f'<source type="image/webp" srcset="{srcset("webp")}" sizes="{sizes}">'
            f'<img src="{base}-{jw}.jpg" alt="{html.escape(alt)}" width="{w}" height="{h}"{load} decoding="async">'
            f'</picture>')


def kicker(num, text):
    return f'<p class="kicker"><span class="idx">{num}</span>{html.escape(text)}</p>'


def hud(label=""):
    """Rohové značky (HUD) nad obrázkom; dekoratívne, pre čítačky skryté."""
    lab = f'<span class="hud-l">{html.escape(label)}</span>' if label else ""
    return ('<span class="hud" aria-hidden="true"><span class="c tl"></span><span class="c tr"></span>'
            f'<span class="c bl"></span><span class="c br"></span>{lab}</span>')


def band(name, alt, label, text):
    """Fotopás cez celú šírku: čiernobiela fotka, rohové značky so štítkom IMG a krátka veta."""
    return (f'<section class="band" aria-label="{html.escape(text)}">\n'
            f'{picture(name, alt, "100vw", "band-img")}\n{hud(label)}\n'
            f'<div class="wrap band-copy"><p>{html.escape(text)}</p></div>\n</section>')


def grid_svg():
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">'
            '<path d="M64 0H0V64" fill="none" stroke="#FFFFFF" stroke-opacity=".045" stroke-width="1"/></svg>\n')


def lora_net_svg():
    """Jemná sieť uzlov LoRa ako mapa (pozadie hero). Deterministická, bez štýlov a skriptov (CSP aj pre SVG)."""
    rnd = random.Random(20261217)
    W, H = 900, 1000
    pts = []
    while len(pts) < 46:
        p = (rnd.uniform(30, W - 30), rnd.uniform(30, H - 30))
        if all((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 > 85 ** 2 for q in pts):
            pts.append(p)
    edges = set()
    for i, p in enumerate(pts):
        near = sorted(range(len(pts)), key=lambda j: (pts[j][0] - p[0]) ** 2 + (pts[j][1] - p[1]) ** 2)[1:4]
        for j in near:
            if (pts[j][0] - p[0]) ** 2 + (pts[j][1] - p[1]) ** 2 < 200 ** 2:
                edges.add(tuple(sorted((i, j))))
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}">']
    # vrstevnice (mapa)
    for k in range(7):
        y0 = 90 + k * 140 + rnd.uniform(-20, 20)
        d = f"M-20 {y0:.0f}"
        for x in range(0, W + 120, 120):
            d += f" S{x + 60:.0f} {y0 + rnd.uniform(-46, 46):.0f} {x + 120:.0f} {y0 + rnd.uniform(-30, 30):.0f}"
        out.append(f'<path d="{d}" fill="none" stroke="#FFFFFF" stroke-opacity=".05" stroke-width="1"/>')
    for i, j in sorted(edges):
        (x1, y1), (x2, y2) = pts[i], pts[j]
        out.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" stroke="#FFFFFF" '
                   f'stroke-opacity=".10" stroke-width="1"/>')
    for k, (x, y) in enumerate(pts):
        if k % 9 == 0:
            out.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="9" fill="none" stroke="#FFFFFF" stroke-opacity=".22"/>')
            out.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="2.6" fill="#38BDF8" fill-opacity=".95"/>')
        else:
            out.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="1.8" fill="#FFFFFF" fill-opacity=".38"/>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


def diagram(t):
    """Schéma LoRa: telefón – Bluetooth – modul gSecCore – rádio LoRa cez uzly MeshCore – modul – telefón."""
    e = html.escape
    return f'''<figure class="diagram">{hud("LoRa · BLE · MeshCore")}<svg viewBox="0 0 960 230" role="img" aria-labelledby="dg-t">
<title id="dg-t">{e(t["dg_label"])}</title>
<g class="dg-lines"><line x1="92" y1="96" x2="242" y2="96"/><line x1="718" y1="96" x2="868" y2="96"/></g>
<g class="dg-radio"><path d="M276 96 Q378 30 480 96 T684 96"/></g>
<g class="dg-mesh"><circle cx="378" cy="66" r="6"/><circle cx="480" cy="96" r="6"/><circle cx="582" cy="126" r="6"/></g>
<g class="dg-node"><circle cx="70" cy="96" r="22"/><circle cx="890" cy="96" r="22"/></g>
<g class="dg-mod"><rect x="242" y="74" width="34" height="44" rx="6"/><rect x="684" y="74" width="34" height="44" rx="6"/></g>
<g class="dg-text">
<text x="70" y="160">{e(t["dg_phone"])}</text><text x="890" y="160">{e(t["dg_phone"])}</text>
<text x="167" y="82">{e(t["dg_bt"])}</text><text x="793" y="82">{e(t["dg_bt"])}</text>
<text x="259" y="160">{e(t["dg_mod"])}</text><text x="701" y="160">{e(t["dg_mod"])}</text>
<text x="480" y="160">{e(t["dg_mesh"])}</text><text class="acc" x="480" y="40">{e(t["dg_radio"])}</text>
</g></svg></figure>'''



def stores_html(t, APP_STORE, GOOGLE_PLAY, live):
    """Odznaky obchodov. live=False (STORES_LIVE v build.py): neaktívne, bez odkazov, so štítkom Coming soon."""
    e = html.escape
    as_img = ('<img class="as" src="/assets/badges/app-store-en.svg" alt="{}" width="144" height="48" '
              'loading="lazy">')
    gp_img = ('<img class="gp" src="/assets/badges/google-play-en.png" width="646" height="250" alt="{}" '
              'loading="lazy">')
    if live:
        return (f'<div class="stores" role="group" aria-label="App stores">'
                f'<a href="{APP_STORE}" rel="noopener">{as_img.format(e(t["app_store_live"]))}</a>'
                f'<a href="{GOOGLE_PLAY}" rel="noopener">{gp_img.format(e(t["google_play_live"]))}</a></div>')
    return (f'<div class="stores soon" role="group" aria-label="{e(t["stores_label"])}">'
            f'<span class="badge" aria-disabled="true">{as_img.format(e(t["app_store"]))}</span>'
            f'<span class="badge" aria-disabled="true">{gp_img.format(e(t["google_play"]))}</span>'
            f'<span class="soon-l" aria-hidden="true">{e(t["soon"])}</span></div>')


def page(SITE, LOGIN, DOWNLOAD, APP_STORE, GOOGLE_PLAY, stores_live=False):
    t = T
    e = html.escape
    cur = f"{SITE}/"
    nav = "".join(f'<li><a href="#{a}">{e(b)}</a></li>' for a, b in t["nav"])
    params = "".join(f"<div><dt>{e(a)}</dt><dd>{e(b)}</dd></div>" for a, b in t["params"])
    specs = "".join(f"<div><dt>{e(a)}</dt><dd>{e(b)}</dd></div>" for a, b in t["os_specs"])
    feats = "".join(f"<li><h3>{e(a)}</h3><p>{e(b)}</p></li>" for a, b in t["gsec_feats"])
    lora = "".join(f"<li>{e(x)}</li>" for x in t["lora_list"])
    steps = "".join(f'<li><span class="num" aria-hidden="true">0{k + 1}</span><h3>{e(a)}</h3><p>{e(b)}</p></li>'
                    for k, (a, b) in enumerate(t["steps"]))
    sees_not = "".join(f"<li>{e(x)}</li>" for x in t["sees_not_list"])
    sees = "".join(f"<li>{e(x)}</li>" for x in t["sees_list"])
    offers = ""
    for name, desc, items, subj in t["offers"]:
        li = "".join(f"<li>{e(x)}</li>" for x in items)
        mail = f"mailto:{CONTACT}?subject={e(subj).replace(' ', '%20')}"
        offers += (f'<li class="offer"><h3>{e(name)}</h3><p class="odesc">{e(desc)}</p><ul class="ticks">{li}</ul>'
                   f'<a class="btn ghost price-btn" href="{mail}">{e(t["price"])}</a></li>')
    stores = stores_html(t, APP_STORE, GOOGLE_PLAY, stores_live)
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(t["title"])}</title>
<meta name="description" content="{e(t["desc"])}">
<meta name="theme-color" content="#0A0A0B">
<meta name="color-scheme" content="dark">
<link rel="canonical" href="{cur}">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="icon" href="/assets/img/icon-32.png" sizes="32x32" type="image/png">
<link rel="apple-touch-icon" href="/assets/img/icon-180.png">
<link rel="manifest" href="/site.webmanifest">
<meta property="og:type" content="website">
<meta property="og:site_name" content="gSec">
<meta property="og:title" content="{e(t["title"])}">
<meta property="og:description" content="{e(t["desc"])}">
<meta property="og:url" content="{cur}">
<meta property="og:image" content="{SITE}/assets/img/og-en.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="gSec: Geopot OS, end-to-end encryption, EU servers and LoRa messaging with gSecCore.">
<meta property="og:locale" content="en_US">
<meta name="twitter:card" content="summary_large_image">
<link rel="preload" href="/assets/fonts/inter-latin-600-normal.woff2" as="font" type="font/woff2" crossorigin>
<link rel="preload" as="image" type="image/avif" imagesrcset="/assets/img/hero-pixel-640.avif 640w, /assets/img/hero-pixel-960.avif 960w, /assets/img/hero-pixel-1400.avif 1400w" imagesizes="(min-width: 960px) 50vw, 92vw">
<link rel="stylesheet" href="/assets/web.css?v={WEB_V}">
</head>
<body class="web">
<a class="skip" href="#content">{e(t["skip"])}</a>
<header class="top">
<div class="bar">
<a class="brand" href="/" aria-label="{e(t["home"])}"><img src="/assets/brand/gsec-wordmark.svg" alt="gSec" width="300" height="160"></a>
<nav class="main" aria-label="{e(t["nav_label"])}"><ul>{nav}</ul></nav>
<div class="tools">
<a class="btn small primary" href="{LOGIN}">{e(t["login"])}</a>
<details class="mnav"><summary>{e(t["menu"])}</summary><ul>{nav}<li><a href="{LOGIN}">{e(t["login"])}</a></li></ul></details>
</div>
</div>
</header>
<main id="content">

<section class="hero">
<div class="wrap hero-grid">
<div class="hero-copy">
<p class="eyebrow">{e(t["eyebrow"])}</p>
<h1>{e(t["h1"])}</h1>
<p class="lead">{e(t["lead"])}</p>
<dl class="params" aria-label="{e(t["params_label"])}">{params}</dl>
<div class="cta"><a class="btn primary" href="#pricing">{e(t["cta_offer"])}</a><a class="btn ghost" href="{LOGIN}">{e(t["login"])}</a></div>
</div>
<figure class="hero-visual">
<img class="net" src="/assets/img/lora-net.svg" alt="" width="900" height="1000">
{picture("hero-pixel", t["hero_alt"], "(min-width: 960px) 50vw, 92vw", "phone", lazy=False)}
{hud("IMG 01 / " + t["hud_hero"])}
<figcaption>{e(t["hero_cap"])}</figcaption>
</figure>
</div>
</section>

<section class="sec" id="os" aria-labelledby="os-h">
<div class="wrap split">
<div>
{kicker("01", t["os_kicker"])}
<h2 id="os-h">{e(t["os_h2"])}</h2>
<p class="body">{e(t["os_p"])}</p>
<img class="os-logo" src="/assets/brand/geopot-os-logo.svg" alt="Geopot OS" width="1720" height="710" loading="lazy">
</div>
<dl class="specs">{specs}</dl>
</div>
</section>

{band("os-phone", t["phone_alt"], t["phone_hud"], t["phone_text"])}

<section class="sec" id="gsec" aria-labelledby="gsec-h">
<div class="wrap split gsec">
<div>
{kicker("02", t["gsec_kicker"])}
<h2 id="gsec-h">{e(t["gsec_h2"])}</h2>
<p class="body">{e(t["gsec_p"])}</p>
<ul class="feats">{feats}</ul>
<div class="cta"><a class="btn primary" href="{DOWNLOAD}">{e(t["dl"])}</a><a class="btn ghost" href="{LOGIN}">{e(t["web"])}</a></div>
{stores}
<p class="small">{e(t["store_name"])}</p>
</div>
<figure class="screens">
<div class="layers">{hud("gSec · web · E2E")}
{picture("gsec-info", t["shot_info_alt"], "(min-width: 960px) 300px, 56vw", "layer back", suffix="-en")}
{picture("gsec-room", t["shot_room_alt"], "(min-width: 960px) 320px, 60vw", "layer front", suffix="-en")}
</div>
<figcaption>{e(t["shots_cap"])}</figcaption>
</figure>
</div>
</section>

{band("eu-servers", t["servers_alt"], t["servers_hud"], t["servers_text"])}

<section class="sec photo-sec" id="lora" aria-labelledby="lora-h">
{picture("lora-mast", t["lora_alt"], "100vw", "sec-bg")}
<div class="wrap">
<div class="narrow">
{kicker("03", t["lora_kicker"])}
<h2 id="lora-h">{e(t["lora_h2"])}</h2>
<p class="body">{e(t["lora_p"])}</p>
<ul class="ticks">{lora}</ul>
</div>
{diagram(t)}
<p class="note">{e(t["lora_note"])}</p>
</div>
</section>

<section class="sec" id="teams" aria-labelledby="team-h">
<div class="wrap split team">
<div class="team-fig">{picture("gsec-call", t["call_alt"], "(min-width: 960px) 40vw, 92vw", "team-img", suffix="-man")}{hud(t["call_hud"])}</div>
<div>
{kicker("04", t["team_kicker"])}
<h2 id="team-h">{e(t["team_h2"])}</h2>
<p class="body">{e(t["team_p"])}</p>
<div class="cta"><a class="btn ghost" href="mailto:{CONTACT}">{CONTACT}</a></div>
</div>
</div>
</section>

{band("crypto-pcb", t["pcb_alt"], t["pcb_hud"], t["pcb_text"])}

<section class="sec" id="encryption" aria-labelledby="enc-h">
<div class="wrap">
{kicker("05", t["enc_kicker"])}
<h2 id="enc-h">{e(t["enc_h2"])}</h2>
<ol class="steps">{steps}</ol>
<div class="honest">
<h3>{e(t["honest_h3"])}</h3>
<div class="cols">
<div><h4 class="no">{e(t["sees_not"])}</h4><ul>{sees_not}</ul></div>
<div><h4 class="yes">{e(t["sees"])}</h4><ul>{sees}</ul></div>
</div>
<p class="note">{e(t["enc_note"])}</p>
</div>
</div>
</section>

<section class="sec" id="pricing" aria-labelledby="off-h">
<div class="wrap">
{kicker("06", t["off_kicker"])}
<h2 id="off-h">{e(t["off_h2"])}</h2>
<ul class="offers">{offers}</ul>
<p class="note">{e(t["price_note"])} <a href="mailto:{CONTACT}">{CONTACT}</a></p>
</div>
</section>

<section class="sec photo-sec start" aria-labelledby="start-h">
{picture("start-aisle", t["aisle_alt"], "100vw", "sec-bg")}
<div class="wrap">
<div class="narrow">
{kicker("07", t["start_kicker"])}
<h2 id="start-h">{e(t["start_h2"])}</h2>
<p class="body">{e(t["start_p"])}</p>
<div class="cta"><a class="btn primary" href="{LOGIN}">{e(t["login"])}</a><a class="btn ghost" href="{DOWNLOAD}">{e(t["dl"])}</a></div>
{stores}
<p class="small">{e(t["platforms"])}</p>
<p class="contact">{e(t["contact"])}: <a href="mailto:{CONTACT}">{CONTACT}</a></p>
</div>
</div>
</section>
</main>

<footer class="foot">
<div class="wrap">
<div class="foot-row">
<p class="by">by gSec</p>
<nav aria-label="{e(t["legal_label"])}"><ul>
<li><a href="/privacy">{e(t["privacy"])}</a></li><li><a href="/terms">{e(t["terms"])}</a></li>
<li><a href="/docs/en/">{e(t["docs"])}</a></li><li><a href="/support">{e(t["help"])}</a></li>
<li><a href="{SOURCE}" rel="noopener">{e(t["source"])}</a></li>
</ul></nav>
</div>
<p class="small"><a href="mailto:{CONTACT}">{CONTACT}</a> · geopot.eu · © 2026 gSec</p>
<p class="tm">{e(t["tm"])}</p>
</div>
</footer>
</body>
</html>
'''


def write_assets(here):
    with open(os.path.join(here, "assets", "img", "lora-net.svg"), "w", encoding="utf-8") as f:
        f.write(lora_net_svg())
    with open(os.path.join(here, "assets", "img", "grid.svg"), "w", encoding="utf-8") as f:
        f.write(grid_svg())
