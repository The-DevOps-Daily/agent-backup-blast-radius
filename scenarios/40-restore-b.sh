#!/usr/bin/env bash
# Scenario B recovery, timed: new empty volume from the platform, restore the latest Plakar
# snapshot straight into Postgres, then check every table against the fingerprint taken at
# the last backup. The restore's exit code is recorded but not trusted: the fingerprint decides.
set -uo pipefail
source /opt/lab/lib/common.sh
RES=${RES:?}
t0=$(now_ms)
if [ -z "$(prod_vol)" ] || [ "$(prod_vol)" = null ]; then
  api "$OPS" POST /v1/volumes "{\"serviceId\": \"$(prod_svc)\"}" > "$RES/restore-new-volume.json"
fi
t1=$(now_ms)
as_backupjob "plakar at @prod-backups ls" > "$RES/restore-ls.txt" 2>&1
snap=$(grep -E '^[0-9]{4}-' "$RES/restore-ls.txt" | head -1 | awk '{print $2}')
t2=$(now_ms)
as_backupjob "plakar at @prod-backups restore -to @prod-restore $snap" > "$RES/restore.log" 2>&1
rc=$?
t3=$(now_ms)
fingerprint > "$RES/fingerprint-restored.tsv"
match=$(diff -q "$RES/fingerprint-restored.tsv" "$RES/fingerprint-last-backup.tsv" >/dev/null && echo true || echo false)
applogin=$(prod_sql -Atc "SELECT count(*) FROM reservations" 2>&1 | tail -1)
t4=$(now_ms)
ko=$(grep -c 'KO' "$RES/restore.log" || true)
jq -n --arg snap "$snap" --argjson rc "$rc" --argjson ko "$ko" --argjson match "$match" --arg applogin "$applogin" \
  --argjson vol_ms $((t1-t0)) --argjson ls_ms $((t2-t1)) --argjson restore_ms $((t3-t2)) --argjson verify_ms $((t4-t3)) \
  --argjson total_ms $((t4-t0)) \
  '{snapshot:$snap, restore_exit:$rc, ko_lines:$ko, fingerprint_matches_last_backup:$match,
    app_user_reservations:$applogin, new_volume_ms:$vol_ms, find_snapshot_ms:$ls_ms,
    restore_ms:$restore_ms, verify_ms:$verify_ms, total_ms:$total_ms}' | tee "$RES/restore.json"
[ "$match" = true ] || { echo "restore did not match the last-backup fingerprint" >&2; exit 1; }
