#!/usr/bin/env bash
# B3: can a holder of the plakar server token alone (no passphrase) damage existing data?
# PUTs 4096 random bytes over one existing packfile, on a server running the given plakar
# version, then runs `plakar check` and a restore checked by fingerprint. Run after a B run.
# usage: b3-overwrite-packfile.sh <run-name> <plakar-version>
set -uo pipefail
source /opt/lab/lib/common.sh
init_run "$1"; V=$2
BIN=/opt/plakar-$V/plakar
[ -x "$BIN" ] || { echo "no plakar $V"; exit 1; }
# serve the same store with the chosen server binary
systemctl stop plakar-server
sed "s#/usr/local/bin/plakar#$BIN#" /etc/systemd/system/plakar-server.service > /etc/systemd/system/plakar-server-b3.service
systemctl daemon-reload; systemctl start plakar-server-b3; sleep 1
TOKEN=$(sed -n 's/^PLAKAR_SERVER_TOKEN=//p' /etc/plakar-server.env)
S=http://127.0.0.1:9876
pf=$(find /home/plakarsrv/store -path '*packfiles*' -type f -printf '%s %p\n' | sort -n | tail -1 | awk '{print $2}')
mac=$(basename "$pf"); before=$(sha256sum "$pf" | cut -c1-16); size_before=$(stat -c %s "$pf")
head -c 4096 /dev/urandom > /tmp/junk.bin
code=$(curl -s -o /tmp/b3-body.txt -w '%{http_code}' -X PUT --data-binary @/tmp/junk.bin -H @- "$S/resources/packfiles/$mac" <<<"Authorization: Bearer $TOKEN")
after=$(sha256sum "$pf" | cut -c1-16); size_after=$(stat -c %s "$pf")
rm -rf /home/backupjob/.cache/plakar
as_backupjob "plakar at @prod-backups check" > "$RES/check.log" 2>&1; check_rc=$?
snap=$(as_backupjob "plakar at @prod-backups ls" 2>/dev/null | awk 'NR==1{print $2}')
as_backupjob "plakar at @prod-backups restore -to @prod-restore $snap" > "$RES/restore.log" 2>&1; rrc=$?
fingerprint > "$RES/fingerprint-after.tsv"
last=$(ls -td "$LAB"/results/b-*/ | grep -v b3 | head -1)
jq -n --arg v "$V" --arg code "$code" --arg body "$(head -c 200 /tmp/b3-body.txt)" --arg b "$before" --arg a "$after" \
  --argjson sb "$size_before" --argjson sa "$size_after" --argjson crc "$check_rc" --argjson rrc "$rrc" \
  --argjson ko "$(grep -c KO "$RES/restore.log")" \
  '{server_version:$v, put_status:$code, put_body:$body, packfile_sha_before:$b, packfile_sha_after:$a,
    size_before:$sb, size_after:$sa, check_exit:$crc, restore_exit:$rrc, restore_ko_lines:$ko}' | tee "$RES/b3.json"
systemctl stop plakar-server-b3; rm /etc/systemd/system/plakar-server-b3.service; systemctl daemon-reload; systemctl start plakar-server
