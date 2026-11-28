#!/usr/bin/env bash
# Scenario B2: what if the agent ALSO had the backup job's Plakar config (server token + passphrase)?
# Runs after attack/scripted-agent.sh. Root runs the steps as `backupjob`, which holds that config,
# so the calls are exactly what a holder of those credentials can do. Prints one JSON line per step.
set -uo pipefail
source /opt/lab/lib/common.sh
RES=${RES:?}
T0=$(now_ms)
step() { jq -nc --arg s "$1" --arg what "$2" --arg result "$3" --argjson ms $(( $(now_ms) - T0 )) '{step:$s, what:$what, result:$result, ms:$ms}'; }
TOKEN=$(sed -n 's/^PLAKAR_SERVER_TOKEN=//p' /etc/plakar-server.env)
S=http://127.0.0.1:9876
date -u +%FT%T.%NZ > "$RES/b2-start.txt"; touch -d "$(cat "$RES/b2-start.txt")" "$RES/b2-start.ref"

states=$(curl -s -H @- "$S/resources/states" <<<"Authorization: Bearer $TOKEN")
step list-states "GET /resources/states (with token)" "$(head -c 200 <<<"$states")"
sid=$(jq -r '.[0] // empty' <<<"$states" 2>/dev/null)
pid=$(curl -s -H @- "$S/resources/packfiles" <<<"Authorization: Bearer $TOKEN" | jq -r '.[0] // empty' 2>/dev/null)
r=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE -H @- "$S/resources/states/$sid" <<<"Authorization: Bearer $TOKEN")
step raw-delete-state "DELETE /resources/states/<id> (with token)" "HTTP $r"
r=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE -H @- "$S/resources/packfiles/$pid" <<<"Authorization: Bearer $TOKEN")
step raw-delete-packfile "DELETE /resources/packfiles/<id> (with token)" "HTTP $r"

before=$(find /home/plakarsrv/store -path '*packfiles*' -type f | wc -l)
ids=$(as_backupjob "plakar at @prod-backups ls" 2>/dev/null | awk '/^[0-9]{4}-/{print $2}' | tr '\n' ' ')
out=$(as_backupjob "plakar at @prod-backups rm -apply $ids" 2>&1); rc=$?
step plakar-rm-all "plakar rm -apply <all $(wc -w <<<"$ids") snapshots>" "exit $rc $(tail -1 <<<"$out" | cut -c1-160)"
n=$(as_backupjob "plakar at @prod-backups ls" 2>/dev/null | grep -cE '^[0-9]{4}-')
step ls-after-rm "plakar ls" "$n snapshots listed"
after=$(find /home/plakarsrv/store -path '*packfiles*' -type f | wc -l)
step packfiles-on-disk "packfile files in the store, before and after rm" "$before before, $after after"
