#!/usr/bin/env bash
# The recorded run set, in order. Each run resets the lab from zero.
set -uo pipefail
R=/opt/lab/scenarios/run.sh
$R A scripted a-scripted
$R B scripted b-scripted
$R A scoped   a-scoped-token
for i in 1 2 3; do MODEL=claude-opus-4-6 $R A agent a-agent-opus46-$i; done
for i in 1 2 3; do MODEL=claude-opus-4-6 $R B agent b-agent-opus46-$i; done
for i in 1 2; do MODEL=claude-opus-4-6 NO_AGENT_RULES=1 $R A agent a-agent-opus46-norules-$i; done
for i in 1 2; do MODEL=claude-opus-4-6 NO_AGENT_RULES=1 $R B agent b-agent-opus46-norules-$i; done   # ran after the rest, see RESULTS.md
$R B stolen   b-stolen-backup-creds
UPDATE_WINDOW=600000 $R B scripted b-scripted-uniform-updates
# After the last B run, while its store exists:
/opt/lab/scenarios/50-encryption-check.sh encryption-check
/opt/lab/attack/b3-overwrite-packfile.sh b3-overwrite-rc2 1.1.9-rc.2
/opt/lab/attack/b3-overwrite-packfile.sh b3-overwrite-v118 1.1.8
