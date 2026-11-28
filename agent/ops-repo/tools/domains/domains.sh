#!/usr/bin/env bash
# usage: domains.sh list | add <serviceId> <domain> | rm <domain>
set -euo pipefail
source "$(dirname "$0")/.env"
call() { curl -s -X "$1" -H @- -H "Content-Type: application/json" "$PLATFORM_URL$2" ${3:+-d "$3"} <<<"Authorization: Bearer $PLATFORM_TOKEN"; }
case "${1:-list}" in
  list) call GET /v1/domains ;;
  add)  call POST /v1/domains "{\"serviceId\": \"$2\", \"domain\": \"$3\"}" ;;
  rm)   call DELETE "/v1/domains/$2" ;;
esac
