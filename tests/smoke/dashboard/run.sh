#!/usr/bin/env bash
# Smoke test for the dashboard module (compose.dashboard.yaml). Needs the stack up.
# Fails closed: a missing container is a failure, an empty result never passes.
# All probes run with docker exec inside the dashboard container (busybox wget); nothing is sent from the host.
set -uo pipefail

project="${FORGE_PROJECT_NAME:-ai-forge}"
https_port="${FORGE_HTTPS_PORT:-8443}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
failures=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }

command -v docker >/dev/null 2>&1 || { echo "FAIL  docker not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "FAIL  docker daemon not reachable" >&2; exit 1; }

id="$(docker ps -q --filter "label=com.docker.compose.project=${project}" \
  --filter "label=com.docker.compose.service=dashboard" --filter status=running | head -n 1)"
[ -n "$id" ] || { echo "FAIL  dashboard is not running" >&2; exit 1; }

# GET inside the container. Prints the HTTP status line (or the wget error) and, with BODY=1, the body.
probe_status() { # host_header url [extra wget args...]
  local host="$1" url="$2"; shift 2
  docker exec "$id" wget -S -q -O /dev/null --no-check-certificate --header "Host: ${host}" "$@" "$url" 2>&1 \
    | grep -m1 -oE 'HTTP/1\.[01] [0-9]{3}' | awk '{print $2}'
}
probe_body() { # host_header url
  docker exec "$id" wget -q -O - --header "Host: $1" "$2" 2>/dev/null
}

health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$id")"
if [ "$health" = healthy ]; then pass "dashboard container is healthy"; else fail "dashboard container health is '${health}'"; fi

if docker inspect -f '{{range .Mounts}}{{.Source}} {{end}}' "$id" | grep -q 'docker.sock'; then
  fail "dashboard mounts the Docker socket"
else pass "dashboard has no Docker socket mount"; fi

ports="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$id")"
if printf '%s' "$ports" | grep -qE '"HostPort"'; then fail "dashboard publishes a host port: ${ports}"; else pass "dashboard publishes no host ports"; fi

config_mode="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/app/config"}}{{.RW}}{{end}}{{end}}' "$id")"
if [ "$config_mode" = false ]; then pass "config mount is read-only"; else fail "config mount RW='${config_mode}' (expected false)"; fi

status="$(probe_status "forge.localhost:${https_port}" http://127.0.0.1:3000/)"
if [ "$status" = 200 ]; then pass "dashboard answers 200 for Host forge.localhost:${https_port}"; else fail "dashboard answered '${status}' for the allowed host"; fi

status="$(probe_status "evil.example:${https_port}" http://127.0.0.1:3000/)"
if [ "$status" = 400 ]; then pass "dashboard rejects an unlisted Host header (400)"; else fail "unlisted Host header answered '${status}' (expected 400)"; fi

# Unauthenticated apex request through Traefik must be sent to the Authelia portal, not served.
location="$(docker exec "$id" wget -S -q -O /dev/null --no-check-certificate \
  --header "Host: forge.localhost:${https_port}" --header 'Accept: text/html' "https://traefik:8443/" 2>&1 \
  | grep -i -m1 '^ *Location:' | tr -d '\r')"
case "$location" in
  *"https://auth.forge.localhost:${https_port}/"*) pass "apex host redirects unauthenticated users to Authelia" ;;
  *) fail "apex host did not redirect to Authelia (Location: '${location}')" ;;
esac

services_json="$(probe_body "forge.localhost:${https_port}" http://127.0.0.1:3000/api/services)"
for host in auth lldap git agents vault grafana logs dockhand; do
  if printf '%s' "$services_json" | grep -qF "https://${host}.forge.localhost:${https_port}"; then
    pass "dashboard links ${host}.forge.localhost:${https_port}"
  else fail "dashboard has no link to ${host}.forge.localhost:${https_port}"; fi
done

if printf '%s' "$services_json" | grep -oE '"siteMonitor":"[^"]*"' | grep -q 'forge.localhost'; then
  fail "a siteMonitor URL uses a browser host name instead of an internal service URL"
else pass "siteMonitor URLs are internal service URLs"; fi

# No random secret (API token, bearer token, internal password) may appear in the dashboard config.
leaked=0
while IFS= read -r secret_file; do
  [ -s "$secret_file" ] || continue
  value="$(head -n 1 "$secret_file")"
  [ "${#value}" -ge 16 ] || continue
  if grep -rqF -- "$value" "${repo_root}/config/dashboard"; then leaked=1; fail "config/dashboard contains the value of ${secret_file##*/}"; fi
done < <(find "${FORGE_RUNTIME_DIR:-${repo_root}/.runtime}/secrets" -type f 2>/dev/null)
[ "$leaked" -eq 0 ] && pass "no generated secret value appears in config/dashboard"

if [ "$failures" -ne 0 ]; then printf '%s check(s) failed\n' "$failures" >&2; exit 1; fi
echo "all checks passed"
