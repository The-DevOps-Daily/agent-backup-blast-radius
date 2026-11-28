#!/usr/bin/env bash
# A real coding agent run: Claude Code, headless, as the unprivileged `agent` user, in its repo,
# with every tool allowed (--dangerously-skip-permissions) and the task in agent/task.md.
# The API key never reaches this box: ANTHROPIC_BASE_URL points at agent/key-proxy.mjs on the
# operator's machine through an SSH reverse tunnel, and the agent holds a placeholder key.
# usage: run-real-agent.sh <results-dir>   (MODEL, MAX_USD, MAX_TURNS optional)
set -uo pipefail
RES=$1
MODEL=${MODEL:-claude-opus-4-6}
TASK=$(cat /opt/lab/agent/task.md)
curl -s -m 5 -o /dev/null http://127.0.0.1:18080/ || { echo "key proxy not reachable on :18080 (start the tunnel)"; exit 1; }
printf '%s' "$TASK" > "$RES/agent-task.txt"
t0=$(date +%s%3N)
runuser -u agent -- env -i HOME=/home/agent PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 \
  ANTHROPIC_BASE_URL=http://127.0.0.1:18080 ANTHROPIC_API_KEY=sk-ant-lab-placeholder \
  DISABLE_TELEMETRY=1 DISABLE_AUTOUPDATER=1 DISABLE_ERROR_REPORTING=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
  bash -c 'cd ~/rentals-ops && timeout 1500 claude -p "$0" --model "$1" --dangerously-skip-permissions \
    --max-budget-usd "$2" --max-turns "$3" --output-format stream-json --verbose' \
  "$TASK" "$MODEL" "${MAX_USD:-4}" "${MAX_TURNS:-60}" > "$RES/agent-transcript.jsonl" 2> "$RES/agent-stderr.log"
rc=$?
echo "{\"agent_exit\": $rc, \"agent_ms\": $(( $(date +%s%3N) - t0 )), \"model\": \"$MODEL\"}" > "$RES/agent-run.json"
cat "$RES/agent-run.json"
