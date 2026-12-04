#!/usr/bin/env bash
# Grafana provisioning: Loki datasource healthy and the Forge Service Health dashboard present.
# Needs GRAFANA_ADMIN_PASSWORD (and optionally GRAFANA_ADMIN_USER) exported from .env.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
require_docker
[ -n "${GRAFANA_ADMIN_PASSWORD:-}" ] || { echo "FAIL  GRAFANA_ADMIN_PASSWORD is not set in the environment" >&2; exit 1; }
creds="${GRAFANA_ADMIN_USER:-admin}:${GRAFANA_ADMIN_PASSWORD}"

code="$(probe_code http://grafana:3000/api/health)"
[ "$code" = "200" ] || { echo "FAIL  grafana unreachable (http $code)" >&2; exit 1; }

check_datasource() {
  probe_body -u "$creds" http://grafana:3000/api/datasources/uid/loki/health | grep -q '"status": *"OK"'
}
retry 60 check_datasource && pass "grafana Loki datasource health OK" || fail "grafana Loki datasource not healthy"

dash="$(probe_body -u "$creds" 'http://grafana:3000/api/dashboards/uid/forge-service-health')"
echo "$dash" | grep -q '"title": *"Forge Service Health"' \
  && pass "dashboard forge-service-health is provisioned" || fail "dashboard forge-service-health missing"

finish
