#!/usr/bin/env bash
# Smoke test for the SCM module (postgres, gitea, gitea-mcp, runner). Requires the stack running
# and the runner registered. Fails (non-zero) on any failed check or missing container; a service
# that is down is always a failure, never a pass. Probes run inside the containers because no
# ports are published.
set -uo pipefail

project="${FORGE_COMPOSE_PROJECT:-ai-forge}"
failures=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }

command -v docker >/dev/null 2>&1 || { echo "FAIL  docker not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "FAIL  docker daemon not reachable" >&2; exit 1; }

container_id() {
  docker ps -q --filter "label=com.docker.compose.project=${project}" \
    --filter "label=com.docker.compose.service=$1" --filter status=running | head -n 1
}

declare -A ids
for service in postgres gitea gitea-mcp runner; do
  id="$(container_id "${service}")"
  ids[${service}]="${id}"
  if [[ -z "${id}" ]]; then fail "${service} is not running"; continue; fi
  state="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}nohealthcheck{{end}}' "${id}" 2>/dev/null || echo missing)"
  if [[ "${state}" == "healthy" ]]; then pass "${service} container healthy"; else fail "${service} health is '${state}'"; fi
done

# Gitea database: the gitea role can log in over the network and the database is Postgres-backed.
if [[ -n "${ids[gitea]}" ]]; then
  body="$(docker exec "${ids[gitea]}" wget -q -O - http://127.0.0.1:3000/api/healthz 2>/dev/null || true)"
  if [[ "${body}" == *'"pass"'* ]]; then pass "gitea /api/healthz reports pass"; else fail "gitea /api/healthz returned '${body}'"; fi
  version="$(docker exec "${ids[gitea]}" wget -q -O - http://127.0.0.1:3000/api/v1/version 2>/dev/null || true)"
  if [[ "${version}" == *'"version"'* ]]; then pass "gitea API answers"; else fail "gitea /api/v1/version returned '${version}'"; fi
fi

if [[ -n "${ids[postgres]}" ]]; then
  has_db="$(docker exec "${ids[postgres]}" psql -U postgres -d postgres -Atc "SELECT 1 FROM pg_database WHERE datname='gitea'" 2>/dev/null || true)"
  if [[ "${has_db}" == "1" ]]; then pass "gitea database exists"; else fail "gitea database missing"; fi
  tables="$(docker exec "${ids[postgres]}" psql -U postgres -d gitea -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema='public'" 2>/dev/null || echo 0)"
  if [[ "${tables:-0}" =~ ^[0-9]+$ ]] && (( tables > 0 )); then pass "gitea schema migrated (${tables} tables)"; else fail "gitea schema empty or unreadable"; fi
fi

# MCP endpoint: GET is rejected (POST only) but a response proves the HTTP server is up.
if [[ -n "${ids[gitea]}" ]]; then
  status="$(docker exec "${ids[gitea]}" wget -q -S -O /dev/null http://gitea-mcp:8080/healthz 2>&1 | awk '/HTTP\//{print $2; exit}')"
  if [[ "${status}" == "200" ]]; then pass "gitea-mcp /healthz reachable from gitea (200)"; else fail "gitea-mcp /healthz status '${status:-none}'"; fi
fi

# Runner: registered, state persisted in the data mount, and no Docker socket mounted anywhere.
if [[ -n "${ids[runner]}" ]]; then
  if docker exec "${ids[runner]}" test -s /data/.runner; then pass "runner registration persisted in /data/.runner"; else fail "runner is not registered"; fi
fi
for service in gitea-mcp runner gitea postgres; do
  [[ -n "${ids[${service}]}" ]] || continue
  if docker inspect --format '{{range .Mounts}}{{.Source}} {{.Destination}}{{"\n"}}{{end}}' "${ids[${service}]}" | grep -q 'docker\.sock'; then
    fail "${service} mounts a Docker socket"
  else pass "${service} has no Docker socket"; fi
  if [[ "$(docker inspect --format '{{.HostConfig.Privileged}}' "${ids[${service}]}")" == "true" ]]; then fail "${service} is privileged"; else pass "${service} not privileged"; fi
  published="$(docker inspect --format '{{json .NetworkSettings.Ports}}' "${ids[${service}]}" | grep -c HostPort || true)"
  if [[ "${published}" == "0" ]]; then pass "${service} publishes no ports"; else fail "${service} publishes host ports"; fi
done

if (( failures > 0 )); then echo "${failures} check(s) failed" >&2; exit 1; fi
echo "scm smoke: all checks passed"
