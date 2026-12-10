#!/usr/bin/env bash
# The published site is reachable and the admin is gated, probed through Traefik from inside the
# stack. Needs the stack up and the CMS seeded (the cms-site container running).
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service gitea_id gitea
# cms-site belongs to the Dockhand-deployed Compose project cms-example, not to ai-forge, so it is
# found by its fixed container name (container_name in deploy/compose.yaml).
site_id="$(docker ps -q --filter 'name=^cms-site$' --filter status=running | head -n 1)"
if [ -z "$site_id" ]; then echo "FAIL  container cms-site is not running" >&2; exit 1; fi

site_status="$(traefik_headers cms.forge.localhost / | head -n 1)"
if [[ "$site_status" == *" 200"* ]]; then pass "cms.forge.localhost serves the site without a login (${site_status})"; else fail "cms.forge.localhost returned '${site_status}' (expected 200)"; fi

admin_headers="$(traefik_headers cms.forge.localhost /admin/)"
if [[ "$(printf '%s' "$admin_headers" | head -n 1)" == *" 302"* ]] && printf '%s' "$admin_headers" | grep -i '^location:' | grep -q 'auth.forge.localhost'; then
  pass "cms.forge.localhost/admin/ redirects an unauthenticated request to Authelia"
else
  fail "cms.forge.localhost/admin/ did not redirect to Authelia ($(printf '%s' "$admin_headers" | head -n 1))"
fi

if traefik_body dockhand.forge.localhost /api/environments | grep -q '"name"'; then
  fail "Dockhand API answered through Traefik without a login (the CMS route must not expose it)"
else
  pass "Dockhand API is still not reachable without Authelia"
fi

finish
