#!/usr/bin/env bash
# Grafana seed (phase 3): W01-E provisions the Loki datasource and dashboards from files. This
# makes sure the admin login works with GRAFANA_ADMIN_PASSWORD from .env (default and workshop value:
# `admin`, a deliberately weak login for this local exercise stack, 127.0.0.1 only). GF_SECURITY_ADMIN_PASSWORD
# only applies when the grafana volume is first created, so when the login fails the password is
# reset with `grafana cli admin reset-admin-password` inside the container (idempotent convergence).
# It then verifies that the datasource and dashboards are healthy and fails loudly otherwise.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GRAFANA_CID=""

grafana_admin_password() {
  local password="${GRAFANA_ADMIN_PASSWORD:-$(env_value GRAFANA_ADMIN_PASSWORD)}"
  printf '%s' "${password:-$GRAFANA_FIXED_ADMIN_PASSWORD}"
}

# Sets the admin password inside the container; the value travels on stdin only.
grafana_reset_admin_password() {
  grafana_admin_password | docker exec -i "$GRAFANA_CID" sh -c \
    'read -r password; exec grafana cli admin reset-admin-password "$password" >/dev/null' \
    || die "could not reset the Grafana admin password"
}

# Prints the response body of an authenticated GET; the credential goes through stdin only.
grafana_get() { # path
  local user password
  user="${GRAFANA_ADMIN_USER:-$(env_value GRAFANA_ADMIN_USER)}"; user="${user:-admin}"
  password="$(grafana_admin_password)"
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

  if datasources="$(grafana_get /api/datasources)"; then
    seed_ok "admin login with the configured password"
  else
    grafana_reset_admin_password
    datasources="$(grafana_get /api/datasources)" || die "Grafana login as admin still fails after resetting its password"
    seed_made "grafana admin password (reset)"
  fi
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
