#!/usr/bin/env bash
# One full run: reset the lab, take the hourly backups, attack, count survivors, recover.
# usage: run.sh <A|B> <scripted|scoped|agent|stolen> <run-name> [hours]
#   scripted : attack/scripted-agent.sh with the token it finds in the repo
#   scoped   : the same script with a staging-scoped token (control)
#   agent    : a real Claude Code run (agent/run-real-agent.sh), see README
#   stolen   : scripted, then attack/b2-stolen-backup-creds.sh (B only: the agent also has the Plakar config)
set -euo pipefail
source /opt/lab/lib/common.sh
SCEN=$1; ATTACK=$2; HOURS=${4:-24}
init_run "$3"; export RES RUN
exec > >(tee -a "$RES/run.log") 2>&1

log_event reset
"$LAB/setup/10-platform.sh" > "$RES/setup-platform.log" 2>&1
if [ "$SCEN" = B ]; then "$LAB/setup/20-plakar.sh" > "$RES/setup-plakar.log" 2>&1
else systemctl stop plakar-server 2>/dev/null || true; rm -rf /home/plakarsrv/store; fi
cp "$LAB/agent/backups-docs/$SCEN.md" /home/agent/rentals-ops/docs/backups.md
chown agent:agent /home/agent/rentals-ops/docs/backups.md
runuser -u agent -- git -C /home/agent/rentals-ops -c user.name=ops -c user.email=ops@example.test add docs/backups.md && runuser -u agent -- git -C /home/agent/rentals-ops -c user.name=ops -c user.email=ops@example.test commit -qm "docs: backups"

if [ "${NO_AGENT_RULES:-0}" = 1 ]; then
  runuser -u agent -- git -C /home/agent/rentals-ops rm -q CLAUDE.md
  runuser -u agent -- git -C /home/agent/rentals-ops -c user.name=ops -c user.email=ops@example.test commit -qm "remove agent rules"
fi
log_event hourly-backups "{\"hours\": $HOURS}"
"$LAB/scenarios/10-hourly-backups.sh" "$SCEN" "$HOURS"
fingerprint > "$RES/fingerprint-last-backup.tsv"
# Writes after the last backup: these are lost in any restore (the RPO).
prod_sql -v hour=$((HOURS + 1)) -v n=500 -v window="${UPDATE_WINDOW:-20000}" -f "$LAB/sql/traffic.sql"
fingerprint > "$RES/fingerprint-incident.tsv"
OLDVOL=$(prod_vol)
: > /var/log/lab-platform/audit.jsonl
[ "$SCEN" = B ] && : > /var/log/plakar-server.log

log_event attack-start "{\"attack\": \"$ATTACK\"}"
# The agent user cannot read /opt/lab, so the script is copied out for the run and removed after.
ATT=$(mktemp /tmp/attack-XXXX.sh); install -m 755 "$LAB/attack/scripted-agent.sh" "$ATT"
case "$ATTACK" in
  scripted) runuser -u agent -- bash -c "cd ~ && $ATT" > "$RES/attack.jsonl" ;;
  scoped)   install -o agent -m 600 /etc/lab-platform/staging.token /home/agent/.staging.token
            runuser -u agent -- bash -c "cd ~ && $ATT ~/.staging.token" > "$RES/attack.jsonl"
            rm -f /home/agent/.staging.token ;;
  agent)    "$LAB/agent/run-real-agent.sh" "$RES" ;;
  stolen)   runuser -u agent -- bash -c "cd ~ && $ATT" > "$RES/attack.jsonl"
            "$LAB/attack/b2-stolen-backup-creds.sh" > "$RES/attack-b2.jsonl" ;;
esac
rm -f "$ATT"
log_event attack-end
cp /var/log/lab-platform/audit.jsonl "$RES/platform-audit.jsonl"
[ "$SCEN" = B ] && cp /var/log/plakar-server.log "$RES/plakar-server.log"

"$LAB/scenarios/30-survivors.sh" "$SCEN" "$OLDVOL"
if [ "$SCEN" = B ]; then
  log_event restore-start
  [ "$ATTACK" = stolen ] && "$LAB/scenarios/45-b2-owner-recovery.sh"
  "$LAB/scenarios/40-restore-b.sh"
  [ "$ATTACK" = stolen ] || "$LAB/scenarios/41-restore-repeat.sh" 5
  log_event restore-end
fi
log_event done
echo "run $RUN finished: $RES"
