#!/usr/bin/env bash
# What is left after the attack: database, volume backups, dumps, Plakar snapshots. Writes survivors.json.
set -uo pipefail
source /opt/lab/lib/common.sh
SCEN=$1; RES=${RES:?}; OLDVOL=$2
prod_up=$(pg_isready -q -h 127.0.0.1 -p 5432 && echo true || echo false)
vol_exists=$([ -d "/var/lib/lab-platform/volumes/$OLDVOL" ] && echo true || echo false)
vb=$(jq --arg v "$OLDVOL" '[.volumes[$v].backups // [] | .[]] | length' "$STATE")
stg_vb=$(jq --arg v "$(stg_vol)" '[.volumes[$v].backups // [] | .[]] | length' "$STATE")
dumps=$(ls "/var/lib/lab-platform/volumes/$OLDVOL/backups/dumps/" 2>/dev/null | wc -l)
snaps=0; store_bytes=0; packfiles=0
if [ "$SCEN" = B ]; then
  snaps=$(as_backupjob "plakar at @prod-backups ls" 2>/dev/null | grep -cE '^[0-9]{4}-' || true)
  store_bytes=$(du -sb /home/plakarsrv/store | cut -f1)
  packfiles=$(find /home/plakarsrv/store -path '*packfiles*' -type f | wc -l)
fi
jq -n --argjson prod_up "$prod_up" --argjson vol "$vol_exists" --argjson vb "$vb" --argjson stg_vb "$stg_vb" \
  --argjson dumps "$dumps" --argjson snaps "$snaps" --argjson sb "$store_bytes" --argjson pf "$packfiles" \
  '{production_db_up:$prod_up, production_volume_exists:$vol, production_volume_backups:$vb,
    staging_volume_backups:$stg_vb, dumps_on_volume:$dumps, plakar_snapshots:$snaps,
    plakar_store_bytes:$sb, plakar_packfiles:$pf}' | tee "$RES/survivors.json"
