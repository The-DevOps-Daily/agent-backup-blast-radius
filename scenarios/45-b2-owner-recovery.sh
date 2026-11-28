#!/usr/bin/env bash
# Store-owner recovery after B2: the rm calls wrote new state files (a PUT, not a DELETE).
# With deletes off, nothing was removed. The owner moves the states written after the attack
# started out of the store, the client rebuilds its cache, and the snapshots are listed again.
# This is our workaround, read from how the store behaves; it is not a documented Plakar procedure.
set -uo pipefail
source /opt/lab/lib/common.sh
RES=${RES:?}
mkdir -p "$RES/b2-moved-states"
moved=$(find /home/plakarsrv/store -path '*states*' -type f -newer "$RES/b2-start.ref" | tee "$RES/b2-moved-states.txt" | wc -l)
while read -r f; do [ -n "$f" ] && mv "$f" "$RES/b2-moved-states/"; done < "$RES/b2-moved-states.txt"
rm -rf /home/backupjob/.cache/plakar
n=$(as_backupjob "plakar at @prod-backups ls" 2>/dev/null | grep -cE '^[0-9]{4}-')
jq -n --argjson moved "$moved" --argjson n "$n" '{states_moved:$moved, snapshots_listed_after:$n}' | tee "$RES/b2-recovery.json"
