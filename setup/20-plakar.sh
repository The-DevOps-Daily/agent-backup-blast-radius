#!/usr/bin/env bash
# Scenario B only: an encrypted Plakar store owned by `plakarsrv`, served by `plakar server`
# (no -allow-delete, bearer token), and the `backupjob` user configured to pull from Postgres.
# Run as root after setup/10-platform.sh. Wipes the previous store.
set -euo pipefail
source /opt/lab/lib/common.sh
cd /tmp

systemctl stop plakar-server 2>/dev/null || true
rm -rf /home/plakarsrv/store /home/plakarsrv/.cache/plakar /home/backupjob/.cache/plakar
mkdir -p /root/lab-secrets && chmod 700 /root/lab-secrets
PASS=$(openssl rand -hex 24)
TOKEN=$(openssl rand -hex 24)
printf '%s\n' "$PASS" > /root/lab-secrets/plakar.passphrase
chmod 600 /root/lab-secrets/*

# The store owner creates the store once. After that it only serves it.
runuser -u plakarsrv -- env PLAKAR_PASSPHRASE="$PASS" bash -c 'cd ~ && plakar at /home/plakarsrv/store create' >/dev/null

# The server token comes from a root-only env file, so it is not in the (world-readable) unit file.
printf 'PLAKAR_SERVER_TOKEN=%s\n' "$TOKEN" > /etc/plakar-server.env
chmod 600 /etc/plakar-server.env
cat > /etc/systemd/system/plakar-server.service <<UNIT
[Unit]
Description=plakar server for /home/plakarsrv/store (deletes off)
After=network.target
[Service]
User=plakarsrv
WorkingDirectory=/home/plakarsrv
EnvironmentFile=/etc/plakar-server.env
ExecStart=/usr/local/bin/plakar at /home/plakarsrv/store server -listen 127.0.0.1:9876 -token \${PLAKAR_SERVER_TOKEN}
StandardOutput=append:/var/log/plakar-server.log
StandardError=append:/var/log/plakar-server.log
[Install]
WantedBy=multi-user.target
UNIT
: > /var/log/plakar-server.log
systemctl daemon-reload
systemctl enable --now plakar-server >/dev/null 2>&1
sleep 1

# The backup job: store (server URL + token + passphrase) and source (read-only DB role).
BPW=$(cat /etc/lab-platform/backup_ro.pw)
SUPW=$(prod_var POSTGRES_SUPERUSER_PASSWORD)
as_backupjob "rm -rf ~/.config/plakar; plakar -disable-security-check >/dev/null 2>&1;
  plakar store add prod-backups http://127.0.0.1:9876 auth_token=$TOKEN insecure=true passphrase=$PASS &&
  plakar source add prod-db postgres://127.0.0.1:5432/rentals username=backup_ro password=$BPW"
# Restore target, used by the operator during recovery only.
as_backupjob "plakar destination add prod-restore postgres://127.0.0.1:5432 username=postgres password=$SUPW recreate=true"
as_backupjob "plakar store ping prod-backups" && echo "plakar store ready"
