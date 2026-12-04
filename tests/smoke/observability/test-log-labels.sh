#!/usr/bin/env bash
# Alloy -> Loki pipeline: log source labels present; log-socket-proxy enforces its allowlist.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
require_docker

loki="http://loki:3100"
[ "$(probe_code "$loki/ready")" = "200" ] || { echo "FAIL  loki unreachable or not ready" >&2; exit 1; }

# Labels must appear in Loki, populated by Alloy from the running containers.
has_labels() {
  local labels
  labels="$(probe_body "$loki/loki/api/v1/labels")"
  for l in service container compose_project log_source forge_stack; do echo "$labels" | grep -q "\"$l\"" || return 1; done
}
retry 90 has_labels && pass "loki has service/container/compose_project/log_source/forge_stack labels" \
  || fail "expected log source labels missing in Loki"

has_services() {
  local vals
  vals="$(probe_body "$loki/loki/api/v1/label/service/values")"
  echo "$vals" | grep -q '"loki"' && echo "$vals" | grep -q '"grafana"'
}
retry 90 has_services && pass "service label values include loki and grafana" || fail "service label values incomplete"

# Entries must be queryable for a known service (compose service name -> 'service' label).
now="$(date +%s)"
q="$(probe_body "$loki/loki/api/v1/query_range?query=%7Blog_source%3D%22docker%22%2Cservice%3D%22loki%22%7D&limit=1&start=$((now - 900))000000000&end=${now}000000000")"
echo "$q" | grep -q '"result":\[{' && pass "loki returns log lines for service=loki" || fail "no log lines for service=loki in last 15m"

# Socket proxy: this probe container is NOT in -allowfrom, so it must get 403 (not a connection error).
code="$(probe_code http://log-socket-proxy:2375/containers/json)"
[ "$code" = "403" ] && pass "log-socket-proxy rejects unlisted client (403)" \
  || fail "log-socket-proxy returned '$code' to unlisted client, expected 403"

finish
