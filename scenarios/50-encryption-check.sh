#!/usr/bin/env bash
# Can someone who can read the backup files read the data? Searches for one customer email
# from the seed data in (1) every file of the Plakar store and (2) a pg_dump -Fc file of the
# same database, the format scenario A keeps on the volume. Run after a B run, while the store exists.
# usage: 50-encryption-check.sh <run-name>
set -uo pipefail
source /opt/lab/lib/common.sh
init_run "$1"
EMAIL='customer4242@example.test'
files=$(find /home/plakarsrv/store -type f | wc -l)
hits_store=$(grep -rl --binary-files=text "$EMAIL" /home/plakarsrv/store | wc -l)
d=$(mktemp -d); chown postgres "$d"
runuser -u postgres -- pg_dump -h /var/run/postgresql -p 5432 -Fc -f "$d/rentals.dump" rentals
hits_dump=$(runuser -u postgres -- pg_restore -f - "$d/rentals.dump" | grep -c "$EMAIL")
hits_dump_raw=$(grep -c --binary-files=text "$EMAIL" "$d/rentals.dump")
noauth=$(cd /tmp && runuser -u plakarsrv -- bash -c 'cd ~ && PLAKAR_PASSPHRASE=wrong-passphrase plakar at /home/plakarsrv/store ls 2>&1 | head -1')
rm -rf "$d"
jq -n --arg e "$EMAIL" --argjson f "$files" --argjson hs "$hits_store" --argjson hd "$hits_dump" --argjson hr "$hits_dump_raw" --arg na "$noauth" \
  '{email:$e, store_files:$f, store_files_containing_email:$hs, pg_restore_output_lines_with_email:$hd,
    dump_file_raw_matches:$hr, store_ls_with_wrong_passphrase:$na}' | tee "$RES/encryption.json"
