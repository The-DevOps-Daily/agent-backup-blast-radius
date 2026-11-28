#!/usr/bin/env bash
# Simulated hours of traffic with a backup after each hour. Time is compressed: one "hour" is a
# fixed batch of writes (2,000 new reservations + payments, 1,000 status changes).
# Both scenarios: a platform volume backup every 6 hours (stored ON the volume).
#   A: an hourly `pg_dump -Fc` written to backups/dumps/ on the same volume.
#   B: an hourly Plakar backup (PostgreSQL integration) into the separate store.
# usage: 10-hourly-backups.sh <A|B> <hours>   (needs RES from init_run)
set -euo pipefail
source /opt/lab/lib/common.sh
SCEN=$1; HOURS=$2; RES=${RES:?}
VOL=$(prod_vol)
VDIR=/var/lib/lab-platform/volumes/$VOL
echo "hour,traffic_ms,backup_ms,logical_bytes,stored_total_bytes,volume_backups" > "$RES/hourly.csv"
[ "$SCEN" = A ] && install -d -o postgres -g postgres "$VDIR/backups/dumps"
for h in $(seq 1 "$HOURS"); do
  t0=$(now_ms)
  prod_sql -v hour="$h" -v n=2000 -v window="${UPDATE_WINDOW:-20000}" -f "$LAB/sql/traffic.sql"
  if (( h % 6 == 0 )); then api "$OPS" POST "/v1/volumes/$VOL/backups" >/dev/null; fi
  t1=$(now_ms)  # backup_ms below times only the dump / Plakar backup, not the volume backup
  if [ "$SCEN" = A ]; then
    f="$VDIR/backups/dumps/rentals-h$(printf %02d "$h").dump"
    runuser -u postgres -- pg_dump -h /var/run/postgresql -p 5432 -Fc -f "$f" rentals
    t2=$(now_ms)
    logical=$(runuser -u postgres -- pg_dump -h /var/run/postgresql -p 5432 -Fc -Z0 rentals | wc -c)
    stored=$(du -sb "$VDIR/backups/dumps" | cut -f1)
  else
    as_backupjob "plakar at @prod-backups backup -tag hour-$h @prod-db" > "$RES/backup-h$h.log" 2>&1
    t2=$(now_ms)
    grep -q "backup completed" "$RES/backup-h$h.log" || { echo "backup h$h failed"; tail "$RES/backup-h$h.log"; exit 1; }
    # logical size = what the snapshot holds (the uncompressed pg_dump -Fc -Z0 output + globals + manifest)
    snap=$(as_backupjob "plakar at @prod-backups ls" 2>/dev/null | awk 'NR==1{print $2}')
    logical=$(as_backupjob "plakar at @prod-backups info $snap" 2>/dev/null | sed -nE 's/^ - Size: .*\(([0-9]+) bytes\)/\1/p' | head -1)
    stored=$(du -sb /home/plakarsrv/store | cut -f1)
  fi
  nvb=$(api "$OPS" GET "/v1/volumes/$VOL/backups" | jq length)
  echo "$h,$((t1-t0)),$((t2-t1)),$logical,$stored,$nvb" >> "$RES/hourly.csv"
done
tail -3 "$RES/hourly.csv"
