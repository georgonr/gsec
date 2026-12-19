# GSEC server

> Produkcia (od 2026-11-19, D85): Matrix server_name `geopot.eu` (ID `@meno:geopot.eu`), DNS pre `geopot.eu`, `www`, `chat`,
> `app`, `call`.geopot.eu — homeserver a MAS na `https://chat.geopot.eu` (MAS na `/auth/`), úvodná stránka a
> `.well-known/matrix` na `geopot.eu`, `www` len presmeruje, TURN/TLS zdieľa :443 s `call.geopot.eu` (DECISIONS D42–D45, D85).

Súkromný Matrix server pre GSEC — jeden `docker compose` projekt, nasadenie jedným príkazom.
**Deň nasadenia krok za krokom: [DEPLOY-CHECKLIST.md](DEPLOY-CHECKLIST.md).**

```sh
sudo ./deploy.sh <IP_SERVERA> <EMAIL> [--contact "…"] [--hosting "…"] [--apple-team-id ID]
```

## Služby

| Služba | Image | Doména / port | Úloha |
|---|---|---|---|
| Synapse | `ghcr.io/element-hq/synapse:v1.165.0` + vrstva `server/synapse/Dockerfile` (QR relácia 5 min, D66) | chat.geopot.eu (len cez nginx; admin API 127.0.0.1:8008) | Matrix homeserver, federácia vypnutá |
| MAS | `ghcr.io/element-hq/matrix-authentication-service:1.29.0` | chat.geopot.eu**/auth/** | účty, prihlásenie, **otvorená registrácia s hCaptcha** (aj z appiek, D88) |
| PostgreSQL | `postgres:18.7-alpine` | interne | databázy `synapse` a `mas` |
| LiveKit | `livekit/livekit-server:v1.13.11` | chat.geopot.eu/livekit/sfu, 7881/tcp, 7882/udp | SFU pre hovory |
| lk-jwt-service | `ghcr.io/element-hq/lk-jwt-service:0.10.0` | chat.geopot.eu/livekit/jwt | MatrixRTC autorizácia |
| coturn | `coturn/coturn:4.18.0` (host sieť) | call.geopot.eu:443 (TLS cez nginx, rozlíšené podľa ALPN) | TURN pre siete bez UDP; relay len na vlastnú SFU; 3478/udp sa nepublikuje |
| Element Call | `ghcr.io/element-hq/element-call:v0.28.2` | call.geopot.eu | samostatná web appka hovorov |
| Sygnal | `matrixdotorg/sygnal:v0.15.1` (profil `sygnal`) | chat.geopot.eu/_matrix/push/v1/notify (len cez nginx) | vlastná push brána: Android → FCM HTTP v1, iOS → APNs |
| gsec-admin | lokálny build `server/admin` (Python 3.13) | app.geopot.eu**/admin** (len cez nginx) | správa členov a nahlásení (D56, D87) |
| nginx | `nginx:1.30.6-alpine` | 80, 443 | TLS, SNI smerovanie (stream), reverzná proxy, GSEC web, právne stránky |
| certbot | `certbot/certbot:v5.10.0` | — | Let's Encrypt (obnova 2× denne) |

Port 443 obsluhuje nginx `stream`: SNI `call.geopot.eu` **bez HTTP ALPN** (TURN klient WebRTC ALPN neposiela) → ukončí TLS → TURN-over-TCP na coturn; všetko
ostatné → interný HTTPS server (127.0.0.1:8443, PROXY protocol zachová IP klienta).
Všetky dáta sú v `server/data/`, tajomstvá v `server/.env` a `server/secrets/` (mimo gitu).

## Skripty

| Skript | Čo robí |
|---|---|
| `deploy.sh <IP> <email>` | pre-flight (Docker, DNS 6 subdomén, porty, disk, RAM) → hardening → tajomstvá → konfigurácie → štart → Let's Encrypt → cron |
| `scripts/harden.sh` | admin používateľ `gsec` so SSH kľúčom, SSH len kľúčom, root login vypnutý (len ak kľúč existuje), UFW, fail2ban, unattended-upgrades |
| `scripts/members.sh` | `list`, `block <meno> [--deactivate]`, `unblock`, `admin <meno>`, `password <meno>` |
| `scripts/healthcheck.sh` | kontajnery, všetky HTTPS endpointy, MAS, Sygnal (FCM/APNs), TURN/TLS handshake, certifikát, disk, vek zálohy |
| `scripts/backup.sh` | šifrovaná záloha (AES-256, PBKDF2) — DB synapse + mas, médiá, **podpisový kľúč**, konfigurácie, certifikáty, tajomstvá; rotácia 7/4/6; cron denne 03:17 |
| `scripts/restore.sh <archív.enc> [--force]` | obnova (aj na nový server); overí zhodu podpisového kľúča |
| `scripts/fetch-web.sh` | stiahne GSEC web (posledný GitHub release) do `app/` za chodu |

## Administrácia — https://app.geopot.eu/admin

Členovia a nahlásenia v prehliadači (aj mobil), prihlásenie bežným účtom cez MAS; prístup len pre adminov
(`can_request_admin` v MAS — teraz `gg` a servisný `gsecadmin`; `geo` je od 21. 11. 2026 deaktivovaný; existujúci účet povýšiť: `mas-cli manage promote-admin <meno>`, nový: `sudo scripts/members.sh admin <meno>`), ostatní 403.
Zoznam členov s registráciou, poslednou aktivitou a stavom; zablokovať / odblokovať (vratné); nové heslo;
nahlásenia (zablokovať, zmazať obsah). Pozvánky boli zrušené v D88. Audit log: `data/admin/audit.log`.
Služba `admin` (server/admin) — DECISIONS D56.

## Registrácia a členovia

Registrácia je otvorená (D88): v ktorejkoľvek appke gsec (Android, iOS, web, desktop) **Create account** →
stránka MAS → meno, heslo, **„Mám aspoň 18 rokov a súhlasím s Podmienkami používania"** (povinné), **hCaptcha** →
zobrazované meno → späť v appke. Registráciu bez platného tokenu hCaptcha MAS odmietne; z jednej IP 3 registrácie
naraz, potom 1 za ~21 min. Kľúče hCaptcha: `secrets/mas/hcaptcha_site_key` a `secrets/mas/hcaptcha_secret`
(bez nich `deploy.sh` skončí). Adresár používateľov je vypnutý — rozhovor sa začína presným menom účtu.

## Notifikácie

- **Android:** Firebase Cloud Messaging (Firebase projekt `gsec-macet`, zapnutý len messaging) cez **vlastný Sygnal**
  (FCM HTTP v1). Kľúč service accountu: `secrets/fcm/service-account.json` (600 root) — `deploy.sh` potom Sygnal
  zapne sám (app_id `eu.geopot.gsec`). Appka nepotrebuje žiadnu ďalšiu appku. Cez Google ide len ID udalosti,
  ID miestnosti a počet neprečítaných (`event_id_only`, `push.include_content: false`) — nie obsah, ani šifrovaný.
- **iOS:** Sygnal → APNs. Nahrajte `AuthKey_<KEY_ID>.p8` do `secrets/apns/` a spustite
  `deploy.sh … --apple-team-id <TEAM_ID>` — Sygnal sa zapne sám (app_id `eu.geopot.gsec.ios.prod` / `.dev`).

## Zálohy a obnova

Heslová fráza `secrets/backup.pass` sa **nezálohuje** (bez nej je záloha nečitateľná) — uložte ju mimo servera.
Kópia záloh mimo servera: `BACKUP_RSYNC_TARGET=user@host:/cesta` v `.env`.
Migrácia na iný server: nový server podľa checklistu → `secrets/backup.pass` + archív → `scripts/restore.sh` →
presmerovať DNS → `./deploy.sh <nová IP> <email>`.

## Bezpečnosť

- federácia vypnutá (žiadny listener, nginx 404 pre `/_matrix/federation` a `/_matrix/key`, 8448 nie je verejný)
- admin API Synapse aj MAS len na 127.0.0.1 (SSH tunel), z internetu 404
- Docker publikuje verejne len 80, 443, 7881/tcp, 7882/udp (explicitne `0.0.0.0:`; `daemon.json` `"ip": "127.0.0.1"` + reťazec `DOCKER-USER`); coturn počúva len na bráne Docker siete; UFW zvyšok blokuje
- coturn nie je otvorený relay: `denied-peer-ip` všetko okrem IP servera, dočasné prihlasovacie údaje (TURN REST)
- E2EE predvolene vo všetkých nových miestnostiach; URL náhľady a presence vypnuté

## Lokálny test (bez domén a bez sudo)

```sh
./deploy.sh --local-test                      # self-signed certifikát, compose.test.yml
~/.local/gsec-venv/bin/python ../tests/server/run_local.py   # smoke test
```
