#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

compose=(docker compose -f docker/docker-compose.yml)
target=${1:-dev}
case "$target" in
  down) exec "${compose[@]}" down ;;
  dev|dev:cf|test) ;;
  *) echo "Usage: $0 [dev|dev:cf|test|down]" >&2; exit 2 ;;
esac

"${compose[@]}" up -d --wait
export PG_URL="postgres://demo:demo@$("${compose[@]}" port pg 5432)/demo"
export VK_URL="valkey://:demo@$("${compose[@]}" port valkey 6379)"
if [[ $target == test ]]; then
  DEMO_PG_VERSION=$("${compose[@]}" exec -T pg psql -U demo -d demo -Atc 'SELECT version()')
  DEMO_VK_VERSION=$("${compose[@]}" exec -T valkey valkey-cli -a demo --no-auth-warning INFO server |
    awk -F: '$1 == "valkey_version" { sub(/\r$/, "", $2); print $2 }')
  : "${DEMO_PG_VERSION:?missing PostgreSQL version}" "${DEMO_VK_VERSION:?missing Valkey version}"
  export DEMO_PG_VERSION DEMO_VK_VERSION
fi
exec bun run "$target"
