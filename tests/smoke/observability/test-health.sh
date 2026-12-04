#!/usr/bin/env bash
# Container health, no published ports, and HTTP health endpoints for the observability module.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
require_docker

for svc in log-socket-proxy loki alloy dozzle grafana; do
  cid="$(service_container "$svc")"
  if [ -z "$cid" ]; then fail "$svc container is not running"; continue; fi
  if [ "$svc" = "loki" ]; then
    # The loki image has no shell/wget/curl, so it has no Docker healthcheck; require running + /ready below.
    state="$(docker inspect -f '{{.State.Status}}' "$cid")"
    if [ "$state" = "running" ]; then pass "loki container is running (readiness probed via /ready below)"; else fail "loki state is '$state'"; fi
  else
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")"
    if [ "$status" = "healthy" ]; then pass "$svc healthcheck is healthy"; else fail "$svc health status is '$status'"; fi
  fi
  ports="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$cid")"
  if echo "$ports" | grep -q '"HostPort"'; then fail "$svc publishes a host port: $ports"; else pass "$svc publishes no host ports"; fi
done

body="$(probe_body http://loki:3100/ready)"
[ "$(probe_code http://loki:3100/ready)" = "200" ] && echo "$body" | grep -q '^ready' && pass "loki /ready" || fail "loki /ready returned '$body'"

[ "$(probe_code http://alloy:12345/-/ready)" = "200" ] && pass "alloy /-/ready" || fail "alloy /-/ready not 200"
[ "$(probe_code http://dozzle:8080/healthcheck)" = "200" ] && pass "dozzle /healthcheck" || fail "dozzle /healthcheck not 200"

body="$(probe_body http://grafana:3000/api/health)"
echo "$body" | grep -Eq '"database": *"ok"' && pass "grafana /api/health" || fail "grafana /api/health returned '$body'"

finish
