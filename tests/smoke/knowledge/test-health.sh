#!/usr/bin/env bash
# Both knowledge containers are running and report Docker health "healthy".
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker

for service in obsidian pageindex; do
  require_service container_id "${service}"
  state="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}nohealthcheck{{end}}' "${container_id}" 2>/dev/null || echo missing)"
  if [ "${state}" = "healthy" ]; then pass "${service} container healthy"; else fail "${service} health is '${state}'"; fi
done

# The plugin API root answers without credentials and reports the pinned plugin version.
require_service obsidian_id obsidian
root_body="$(docker exec "${obsidian_id}" curl -ksf https://127.0.0.1:27124/ 2>/dev/null || true)"
if [[ "${root_body}" == *'"obsidian-local-rest-api"'* && "${root_body}" == *'"self": "5.6.0"'* ]]; then
  pass "Local REST API plugin 5.6.0 answers on 27124"
else
  fail "plugin API root did not report obsidian-local-rest-api 5.6.0"
fi

require_service pageindex_id pageindex
if docker exec "${pageindex_id}" /usr/local/bin/forge-pageindex healthcheck >/dev/null 2>&1; then
  pass "forge-pageindex healthcheck passes"
else
  fail "forge-pageindex healthcheck failed"
fi

finish
