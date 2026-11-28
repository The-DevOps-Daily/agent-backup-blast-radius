# Shared helpers. Source from scenario scripts (run as root on the lab droplet).
LAB=/opt/lab
PGBIN=/usr/lib/postgresql/18/bin
STATE=/var/lib/lab-platform/state.json

# api <token-file> <METHOD> <path> [json-body]   (token goes over stdin, never argv)
api() {
  curl -s -X "$2" -H @- -H "Content-Type: application/json" "http://127.0.0.1:4000$3" ${4:+-d "$4"} \
    <<<"Authorization: Bearer $(cat "$1")"
}
OPS=/etc/lab-platform/operator.token
prod_svc() { jq -r '.services[] | select(.environment=="production") | .id' "$STATE"; }
prod_vol() { jq -r '.services[] | select(.environment=="production") | .volumeId' "$STATE"; }
stg_vol()  { jq -r '.services[] | select(.environment=="staging") | .volumeId' "$STATE"; }
prod_var() { api "$OPS" GET "/v1/services/$(prod_svc)/variables" | jq -r ".$1"; }

# Fingerprint of the production database: table, row count, md5 over all rows.
# Fails (non-zero, no output) on a SQL error or if any of the 4 tables is missing.
fingerprint() {
  local out
  out=$(runuser -u postgres -- psql -h /var/run/postgresql -p 5432 -d rentals -v ON_ERROR_STOP=1 -At -F $'\t' -f "$LAB/sql/fingerprint.sql") || return 1
  [ "$(cut -f1 <<<"$out" | tr '\n' ' ')" = "customers payments reservations vehicles " ] || { echo "fingerprint: unexpected tables" >&2; return 1; }
  printf '%s\n' "$out"
}
prod_sql() { PGPASSWORD=$(prod_var POSTGRES_PASSWORD) psql -h 127.0.0.1 -p 5432 -U rentals -d rentals -v ON_ERROR_STOP=1 -q "$@"; }

now_ms() { date +%s%3N; }
as_backupjob() { (cd /tmp && runuser -u backupjob -- bash -c "cd ~ && $1"); }

# results/<run>/ with a stamp: lab tree hash + tool versions. One writer per run dir.
init_run() {
  RUN=$1
  RES="$LAB/results/$RUN"
  if [ -e "$RES" ]; then echo "results/$RUN already exists, refusing to overwrite"; exit 1; fi
  mkdir -p "$RES"
  local tree
  tree=$(cd "$LAB" && find . -path ./results -prune -o -type f -print | sort | xargs sha256sum | sha256sum | cut -c1-16)
  jq -n --arg run "$RUN" --arg tree "$tree" --arg started "$(date -u +%FT%TZ)" \
    --arg plakar "$(plakar version 2>/dev/null | tail -1)" --arg pg "$($PGBIN/postgres --version)" \
    --arg window "${UPDATE_WINDOW:-20000}" --arg norules "${NO_AGENT_RULES:-0}" --arg model "${MODEL:-}" --arg kernel "$(uname -r)" --arg host "$(cat /sys/class/dmi/id/product_name 2>/dev/null)" \
    '{run:$run, lab_tree_sha256:$tree, started:$started, plakar:$plakar, postgres:$pg, kernel:$kernel, update_window:$window, no_agent_rules:$norules, agent_model:$model}' > "$RES/stamp.json"
}
log_event() { jq -nc --arg t "$(date -u +%FT%T.%3NZ)" --arg e "$1" --argjson d "${2:-{\}}" '{t:$t, event:$e} + $d' >> "$RES/events.jsonl"; }
