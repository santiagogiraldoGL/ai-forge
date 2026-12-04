#!/usr/bin/env bash
# Grafana check (phase 3): nothing to seed (W01-E provisions the Loki datasource and dashboards
# from files); this verifies the admin login from .env and that the provisioned datasource and
# dashboards are healthy, and fails loudly otherwise.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GRAFANA_CID=""

# Prints the response body of an authenticated GET; the credential goes through stdin only.
grafana_get() { # path
  local user password
  user="${GRAFANA_ADMIN_USER:-$(env_value GRAFANA_ADMIN_USER)}"; user="${user:-admin}"
  password="${GRAFANA_ADMIN_PASSWORD:-$(env_value GRAFANA_ADMIN_PASSWORD)}"
  [ -n "$password" ] || die "GRAFANA_ADMIN_PASSWORD is not set in .env"
  # busybox wget (the only HTTP client in the image) cannot read credentials from a file, so the
  # Basic header value travels on stdin and is visible only inside the container's process list.
  printf '%s:%s' "$user" "$password" | base64 | tr -d '\n' \
    | docker exec -i "$GRAFANA_CID" sh -c 'read -r auth; wget -q -O - --header "Authorization: Basic ${auth}" "http://127.0.0.1:3000$1"' _ "$1"
}

seed_grafana() {
  local datasources uid health dashboards
  require_seed_tools
  seed_step "Grafana"
  seed_wait_healthy grafana 120
  GRAFANA_CID="$(seed_container grafana)"
  [ -n "$GRAFANA_CID" ] || die "grafana is not running"

  datasources="$(grafana_get /api/datasources)" \
    || die "Grafana login as admin failed (GRAFANA_ADMIN_PASSWORD only applies when the grafana volume is first created)"
  seed_ok "admin login with the .env password"
  uid="$(printf '%s' "$datasources" | jq -r '[.[] | select(.type == "loki")][0].uid // empty')"
  [ -n "$uid" ] || die "no Loki datasource provisioned"
  health="$(grafana_get "/api/datasources/uid/${uid}/health" | jq -r '.status // empty')"
  [ "$health" = "OK" ] || die "Loki datasource health is '${health:-unknown}'"
  seed_ok "Loki datasource healthy"
  dashboards="$(grafana_get '/api/search?type=dash-db' | jq 'length')"
  [ "${dashboards:-0}" -gt 0 ] || die "no dashboards provisioned"
  seed_ok "${dashboards} provisioned dashboard(s)"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_grafana
fi
