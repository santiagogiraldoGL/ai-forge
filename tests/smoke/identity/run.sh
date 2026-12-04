#!/usr/bin/env bash
# Smoke test for the identity module. Requires the stack to be running.
# Fails (non-zero) if any check fails or a service is unreachable; never passes on an empty result.
set -uo pipefail

bind_address="${FORGE_BIND_ADDRESS:-127.0.0.1}"
https_port="${FORGE_HTTPS_PORT:-8443}"
http_port="${FORGE_HTTP_PORT:-8080}"
project="${FORGE_PROJECT_NAME:-ai-forge}"
compose_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../infra/compose" && pwd)"
failures=0

pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1" >&2; failures=$((failures + 1)); }

check_status() { # description expected_status curl_args...
  local description="$1" expected="$2"; shift 2
  local status
  status="$(curl -ksS -o /dev/null -w '%{http_code}' --max-time 10 "$@" 2>/dev/null)" || status="000"
  if [[ "${status}" == "${expected}" ]]; then pass "${description} (${status})"; else fail "${description}: expected ${expected}, got ${status}"; fi
}

container_health() { # service
  local container_id
  container_id="$(docker compose -p "${project}" -f "${compose_dir}/compose.yaml" -f "${compose_dir}/compose.identity.yaml" ps -q "$1" 2>/dev/null)"
  [[ -n "${container_id}" ]] || { echo "missing"; return; }
  docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}nohealthcheck{{end}}' "${container_id}" 2>/dev/null || echo "missing"
}

for service in traefik authelia lldap; do
  state="$(container_health "${service}")"
  if [[ "${state}" == "healthy" ]]; then pass "${service} container healthy"; else fail "${service} container health is '${state}'"; fi
done

# Authelia health through the proxy (TLS, self-signed -> -k) must be 200 and report OK.
body="$(curl -ksS --max-time 10 --resolve "auth.forge.localhost:${https_port}:${bind_address}" "https://auth.forge.localhost:${https_port}/api/health" 2>/dev/null || true)"
if [[ "${body}" == *'"OK"'* || "${body}" == *'OK'* ]]; then pass "authelia /api/health via Traefik"; else fail "authelia /api/health via Traefik returned '${body}'"; fi

check_status "LLDAP UI reachable via Traefik" 200 --resolve "lldap.forge.localhost:${https_port}:${bind_address}" "https://lldap.forge.localhost:${https_port}/"
check_status "HTTP redirects to HTTPS" 308 --resolve "auth.forge.localhost:${http_port}:${bind_address}" "http://auth.forge.localhost:${http_port}/"
check_status "unknown host returns 404 (no default route)" 404 --resolve "unknown.forge.localhost:${https_port}:${bind_address}" "https://unknown.forge.localhost:${https_port}/"

# Private exposure: only Traefik may publish ports; LDAP/Authelia/LLDAP ports must not be reachable on the host.
for port in 9091 3890 17170 8082; do
  if (exec 3<>"/dev/tcp/${bind_address}/${port}") 2>/dev/null; then fail "port ${port} is reachable on ${bind_address}"; else pass "port ${port} not published"; fi
done

published="$(docker ps --filter "label=com.docker.compose.project=${project}" --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -E '(0\.0\.0\.0|\[::\]):[0-9]+->' || true)"
if [[ -z "${published}" ]]; then pass "no port bound to all interfaces"; else fail "ports bound to all interfaces: ${published}"; fi

if (( failures > 0 )); then echo "${failures} check(s) failed" >&2; exit 1; fi
echo "identity smoke: all checks passed"
