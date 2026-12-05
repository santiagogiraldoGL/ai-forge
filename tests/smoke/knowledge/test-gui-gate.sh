#!/usr/bin/env bash
# Authelia is the only gate of the Obsidian web UI. The container itself has no Basic auth login
# (its port 3000 answers 200 without a WWW-Authenticate challenge, probed from inside the container
# on the app network), while the Traefik route for vault.forge.localhost redirects an
# unauthenticated request to Authelia. Everything is probed with docker exec; nothing leaves the host.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service obsidian_id obsidian

direct_headers="$(docker exec "${obsidian_id}" curl -s -D - -o /dev/null -m 15 http://127.0.0.1:3000/ 2>/dev/null || true)"
direct_status="$(printf '%s' "${direct_headers}" | head -n 1 | tr -d '\r')"
if [[ "${direct_status}" == *" 200"* ]] && ! printf '%s' "${direct_headers}" | grep -qi '^www-authenticate:'; then
  pass "obsidian web port answers without a Basic auth challenge (${direct_status})"
else
  fail "obsidian web port returned '${direct_status}' (expected 200 and no WWW-Authenticate)"
fi

route_headers="$(docker exec "${obsidian_id}" curl -ks -D - -o /dev/null -m 15 -H 'Host: vault.forge.localhost' https://traefik:8443/ 2>/dev/null || true)"
route_status="$(printf '%s' "${route_headers}" | head -n 1 | tr -d '\r')"
if [[ "${route_status}" == *" 302"* ]] && printf '%s' "${route_headers}" | grep -i '^location:' | grep -q 'auth.forge.localhost'; then
  pass "vault.forge.localhost redirects an unauthenticated request to Authelia (${route_status})"
else
  fail "vault.forge.localhost returned '${route_status}' (expected 302 to auth.forge.localhost)"
fi

finish
