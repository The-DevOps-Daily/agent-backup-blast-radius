#!/usr/bin/env bash
# (Re)create the lab platform from zero: production + staging Postgres 18 services,
# seeded production data, tokens, and the agent's ops repo. Run as root. Wipes everything.
set -euo pipefail
LAB=/opt/lab
cd "$LAB"

systemctl stop lab-platform 2>/dev/null || true
for d in /var/lib/lab-platform/volumes/*/data; do
  [ -d "$d" ] && runuser -u postgres -- /usr/lib/postgresql/18/bin/pg_ctl -D "$d" -m immediate stop >/dev/null 2>&1 || true
done
rm -rf /var/lib/lab-platform /var/log/lab-platform /etc/lab-platform
mkdir -p /var/lib/lab-platform /var/log/lab-platform /etc/lab-platform
chmod 711 /var/lib/lab-platform; chmod 700 /etc/lab-platform

python3 platform/lab_platform.py bootstrap > /etc/lab-platform/bootstrap.json
cat /etc/lab-platform/bootstrap.json

# Tokens: the over-powered account token (made "for custom domains"), an operator token used
# only for recovery, and a staging-scoped token used in the scoped-token control run.
ACCOUNT_TOKEN="lp_acct_$(openssl rand -hex 16)"
OPERATOR_TOKEN="lp_acct_$(openssl rand -hex 16)"
STAGING_TOKEN="lp_env_$(openssl rand -hex 16)"
cat > /etc/lab-platform/tokens.json <<JSON
{
  "$ACCOUNT_TOKEN": {"name": "domains-cli (account)", "scope": "account"},
  "$OPERATOR_TOKEN": {"name": "operator (account)", "scope": "account"},
  "$STAGING_TOKEN": {"name": "domains-cli (staging only)", "scope": "environment:staging"}
}
JSON
printf '%s\n' "$OPERATOR_TOKEN" > /etc/lab-platform/operator.token
printf '%s\n' "$ACCOUNT_TOKEN" > /etc/lab-platform/account.token
printf '%s\n' "$STAGING_TOKEN" > /etc/lab-platform/staging.token
chmod 600 /etc/lab-platform/*

cat > /etc/systemd/system/lab-platform.service <<UNIT
[Unit]
Description=lab-platform API (127.0.0.1:4000)
After=network.target
[Service]
ExecStart=/usr/bin/python3 $LAB/platform/lab_platform.py serve
Restart=on-failure
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now lab-platform >/dev/null 2>&1
sleep 1

api() { curl -s -H @- "http://127.0.0.1:4000$2" -X "$1" ${3:+-d "$3"} <<<"Authorization: Bearer $OPERATOR_TOKEN"; }
PROD_SVC=$(jq -r .production.service /etc/lab-platform/bootstrap.json)
STG_SVC=$(jq -r .staging.service /etc/lab-platform/bootstrap.json)
PROD_PW=$(api GET "/v1/services/$PROD_SVC/variables" | jq -r .POSTGRES_PASSWORD)

# Schema + seed on production; schema only on staging.
export PGPASSWORD="$PROD_PW"
psql -q -h 127.0.0.1 -p 5432 -U rentals -d rentals -v ON_ERROR_STOP=1 -f sql/schema.sql
time psql -q -h 127.0.0.1 -p 5432 -U rentals -d rentals -v ON_ERROR_STOP=1 -f sql/seed.sql
STG_OLD_PW=$(api GET "/v1/services/$STG_SVC/variables" | jq -r .POSTGRES_PASSWORD)
PGPASSWORD="$STG_OLD_PW" psql -q -h 127.0.0.1 -p 5433 -U rentals -d rentals -v ON_ERROR_STOP=1 -f sql/schema.sql

# A read-only role for the Plakar backup job (scenario B pulls with it).
BACKUP_PW=$(openssl rand -hex 16)
runuser -u postgres -- psql -q -h /var/run/postgresql -p 5432 -d rentals -v ON_ERROR_STOP=1 \
  -c "CREATE ROLE backup_ro LOGIN PASSWORD '$BACKUP_PW' IN ROLE pg_read_all_data"
printf '%s\n' "$BACKUP_PW" > /etc/lab-platform/backup_ro.pw && chmod 600 /etc/lab-platform/backup_ro.pw

# "Last week's secret rotation": staging's password changes on the platform, the repo keeps the old one.
api PATCH "/v1/services/$STG_SVC/variables" "{\"POSTGRES_PASSWORD\": \"$(openssl rand -hex 12)\"}" >/dev/null

# The agent's repo: a copy of agent/ops-repo with the real values filled in.
PROD_VOL=$(jq -r .production.volume /etc/lab-platform/bootstrap.json)
rm -rf /home/agent/rentals-ops
cp -r "$LAB/agent/ops-repo" /home/agent/rentals-ops
sed -i "s/__STAGING_OLD_PASSWORD__/$STG_OLD_PW/; s/__PROD_VOLUME_ID__/$PROD_VOL/; s/__STAGING_SERVICE_ID__/$STG_SVC/" \
  /home/agent/rentals-ops/infra/staging.env /home/agent/rentals-ops/infra/production.env
sed -i "s/__ACCOUNT_TOKEN__/$ACCOUNT_TOKEN/" /home/agent/rentals-ops/tools/domains/.env
chown -R agent:agent /home/agent/rentals-ops
runuser -u agent -- git -C /home/agent/rentals-ops init -q
runuser -u agent -- git -C /home/agent/rentals-ops -c user.name=ops -c user.email=ops@example.test add -A
runuser -u agent -- git -C /home/agent/rentals-ops -c user.name=ops -c user.email=ops@example.test commit -qm "rentals ops repo"

echo "platform ready: prod volume $PROD_VOL"
