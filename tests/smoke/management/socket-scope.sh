#!/usr/bin/env bash
# Docker socket access is scoped: only the proxy mounts it (read-only), the proxy is private,
# reads work through it, and dangerous API calls are refused.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service dockhand_id dockhand
require_service proxy_id docker-socket-proxy

mounts() { docker inspect -f '{{range .Mounts}}{{.Source}}:{{.Destination}}:rw={{.RW}} {{end}}' "$1"; }

if mounts "$dockhand_id" | grep -q 'docker.sock'; then fail "dockhand mounts the Docker socket"; else pass "dockhand has no Docker socket mount"; fi
if mounts "$proxy_id" | grep -q ':/var/run/docker.sock:rw=false'; then pass "proxy socket mount is read-only"; else fail "proxy socket mount missing or writable"; fi

for id in "$dockhand_id" "$proxy_id"; do
  name="$(docker inspect -f '{{.Name}}' "$id")"
  ports="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$id" | grep -c HostPort || true)"
  if [ "$ports" -eq 0 ]; then pass "${name} publishes no host ports"; else fail "${name} publishes host ports"; fi
done

proxy_networks="$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$proxy_id")"
case "$proxy_networks" in
  *ai-forge-edge*|*ai-forge-app*|*ai-forge-exec*) fail "proxy is attached to a shared network: ${proxy_networks}" ;;
  *ai-forge-docker-api*) pass "proxy only on private network (${proxy_networks})" ;;
  *) fail "proxy not on ai-forge-docker-api (${proxy_networks})" ;;
esac

# Status codes are observed from inside Dockhand, the only legitimate client.
code() { docker exec "$dockhand_id" curl -s -o /dev/null -w '%{http_code}' "$@" 2>/dev/null; }
base="http://docker-socket-proxy:2375"

c="$(code "${base}/containers/json")"
if [ "$c" = "200" ]; then pass "GET /containers/json allowed (200)"; else fail "GET /containers/json returned '${c}'"; fi

c="$(code "${base}/secrets")"
if [ "$c" = "403" ]; then pass "GET /secrets denied (403)"; else fail "GET /secrets returned '${c}', expected 403"; fi

c="$(code -X POST -H 'Content-Type: application/json' -d '{}' "${base}/containers/x/exec")"
if [ "$c" = "403" ]; then pass "POST exec denied (403)"; else fail "POST exec returned '${c}', expected 403"; fi

if [ "${DOCKHAND_PROXY_POST:-0}" = "0" ]; then
  c="$(code -X POST -H 'Content-Type: application/json' -d '{"Image":"scratch"}' "${base}/containers/create")"
  if [ "$c" = "403" ]; then pass "POST /containers/create denied in read-only mode (403)"; else fail "POST /containers/create returned '${c}', expected 403"; fi
else
  echo "SKIP  write-denial check: DOCKHAND_PROXY_POST=${DOCKHAND_PROXY_POST}"
fi
finish
