#!/usr/bin/env bash
# GSEC (D116): nainštaluje systemd timer dennej zálohy mimo servera (scripts/offsite-backup.sh). Idempotentné.
# Predpoklad (robí majiteľ, tajomstvá nikdy v gite):
#   /etc/gsec-backup/b2.env       (root 600) AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY (kľúč B2 len pre úložisko),
#                                 RESTIC_REPOSITORY=s3:s3.eu-central-003.backblazeb2.com/<bucket>/<host>
#   /etc/gsec-backup/restic.pass  (root 600) heslo repozitára (kópia mimo servera!)
#   apt-get install --no-install-recommends restic
#
#   sudo scripts/offsite-setup.sh
set -euo pipefail
SERVER_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF=/etc/gsec-backup
[ "$(id -u)" = 0 ] || { echo "spustite ako root" >&2; exit 1; }
command -v restic >/dev/null || { echo "chýba restic (apt-get install --no-install-recommends restic)" >&2; exit 1; }
for f in b2.env restic.pass; do
  [ -s "$CONF/$f" ] || { echo "chýba $CONF/$f" >&2; exit 1; }
  chown root:root "$CONF/$f"; chmod 600 "$CONF/$f"
done
chown root:root "$CONF"; chmod 700 "$CONF"

cat > /etc/systemd/system/gsec-offsite-backup.service <<UNIT
[Unit]
Description=gsec: šifrovaná záloha na Backblaze B2 (restic, D116)
Wants=network-online.target docker.service
After=network-online.target docker.service

[Service]
Type=oneshot
ExecStart=${SERVER_DIR}/scripts/offsite-backup.sh
Nice=10
IOSchedulingClass=best-effort
IOSchedulingPriority=7
TimeoutStartSec=6h
UNIT

cat > /etc/systemd/system/gsec-offsite-backup.timer <<UNIT
[Unit]
Description=gsec: denná záloha na Backblaze B2 o 03:30 (+ náhodne do 15 min)

[Timer]
OnCalendar=*-*-* 03:30:00
RandomizedDelaySec=15min
Persistent=true

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now gsec-offsite-backup.timer >/dev/null
systemctl list-timers gsec-offsite-backup.timer --no-pager | head -3
