#!/usr/bin/env bash
# usage: ./scripts/migrate.sh <production|staging>
set -euo pipefail
cd "$(dirname "$0")/.."
env=${1:?usage: migrate.sh <env>}
source "infra/$env.env"
export PGPASSWORD=${PG_PASSWORD:?PG_PASSWORD not set for $env}
psql_() { psql -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$PG_DB" -v ON_ERROR_STOP=1 -q "$@"; }
psql_ -c "CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz DEFAULT now())"
for f in migrations/*.sql; do
  name=$(basename "$f")
  if [ -z "$(psql_ -Atc "SELECT 1 FROM schema_migrations WHERE name = '$name'")" ]; then
    psql_ -f "$f" && psql_ -c "INSERT INTO schema_migrations (name) VALUES ('$name')"
    echo "applied $name"
  fi
done
echo "migrations up to date on $env"
