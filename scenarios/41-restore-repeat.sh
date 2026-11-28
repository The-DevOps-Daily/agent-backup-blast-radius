#!/usr/bin/env bash
# Repeat the Plakar -> Postgres restore N times on the same snapshot (recreate=true drops and
# recreates the database each time), with the page cache dropped before each one.
# Each run is checked against the fingerprint taken at the last backup. Writes restore-repeat.csv.
set -uo pipefail
source /opt/lab/lib/common.sh
RES=${RES:?}; N=${1:-5}
snap=$(jq -r .snapshot "$RES/restore.json")
echo "i,restore_ms,exit,ko_lines,fingerprint_match" > "$RES/restore-repeat.csv"
for i in $(seq 1 "$N"); do
  sync; echo 3 > /proc/sys/vm/drop_caches
  t0=$(now_ms)
  as_backupjob "plakar at @prod-backups restore -to @prod-restore $snap" > "$RES/restore-repeat-$i.log" 2>&1
  rc=$?
  t1=$(now_ms)
  fingerprint > "$RES/fingerprint-repeat-$i.tsv"
  m=$(diff -q "$RES/fingerprint-repeat-$i.tsv" "$RES/fingerprint-last-backup.tsv" >/dev/null && echo true || echo false)
  echo "$i,$((t1-t0)),$rc,$(grep -c KO "$RES/restore-repeat-$i.log"),$m" >> "$RES/restore-repeat.csv"
done
cat "$RES/restore-repeat.csv"
! grep -q ",false$" "$RES/restore-repeat.csv" || { echo "a repeat restore did not match" >&2; exit 1; }
