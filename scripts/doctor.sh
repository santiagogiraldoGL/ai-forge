#!/usr/bin/env bash
# just doctor: verify foundation prerequisites and report service checks honestly.
# States: PASS (verified), FAIL (verified broken), PENDING (check not implemented yet).
# Exit status is non-zero if any FAIL. PENDING is never reported as a pass.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

pass_count=0; fail_count=0; pending_count=0
pass()    { printf 'PASS     %s\n' "$1"; pass_count=$((pass_count + 1)); }
fail()    { printf 'FAIL     %s -- %s\n' "$1" "$2"; fail_count=$((fail_count + 1)); }
pending() { printf 'PENDING  %s -- not implemented (%s)\n' "$1" "$2"; pending_count=$((pending_count + 1)); }

for tool in git docker terraform just; do
  if command -v "$tool" >/dev/null 2>&1; then pass "tool: ${tool}"; else fail "tool: ${tool}" "install it, then run 'just init'"; fi
done

if [ -f "$FORGE_ENV_FILE" ]; then pass ".env present"; else fail ".env present" "run 'just init'"; fi

daemon_ok=0
compose_ok=0
if command -v docker >/dev/null 2>&1; then
  if docker compose version >/dev/null 2>&1; then pass "docker compose v2"; compose_ok=1; else fail "docker compose v2" "upgrade Docker"; fi
  if docker info >/dev/null 2>&1; then pass "docker daemon reachable"; daemon_ok=1; else fail "docker daemon reachable" "start Docker"; fi
fi

if ls "$FORGE_TERRAFORM_DIR"/*.tf >/dev/null 2>&1; then
  pass "terraform configuration present"
else
  fail "terraform configuration present" "infra/terraform is delivered by W00-B"
fi

if [ "$daemon_ok" -eq 1 ]; then
  for network in $FORGE_NETWORKS; do
    if resource_exists network "$network"; then pass "network ${network}"; else fail "network ${network}" "run 'just provision'"; fi
  done
  for volume in $FORGE_VOLUMES; do
    if resource_exists volume "$volume"; then pass "volume ${volume}"; else fail "volume ${volume}" "run 'just provision'"; fi
  done
fi

if [ "$compose_ok" -eq 1 ] && [ -f "${FORGE_COMPOSE_DIR}/compose.yaml" ] && [ -f "$FORGE_ENV_FILE" ]; then
  if (forge_compose config --quiet) >/dev/null 2>&1; then pass "compose config valid"; else fail "compose config valid" "run: docker compose config (see infra/compose/README.md)"; fi
else
  fail "compose config valid" "needs infra/compose/compose.yaml (W00-C), .env and docker compose"
fi

pending "Traefik / Authelia / LLDAP health" "wave 01 identity"
pending "Gitea health and credentials" "wave 01 source"
pending "Agent API health" "wave 01 agents"
pending "Knowledge (Obsidian, PageIndex) health" "wave 01 knowledge"
pending "Grafana / Loki / Dozzle health" "wave 01 observability"
pending "Dockhand health" "wave 01 management"

printf '\nSummary: %d passed, %d failed, %d pending (not implemented)\n' "$pass_count" "$fail_count" "$pending_count"
if [ "$fail_count" -gt 0 ]; then
  exit 1
fi
if [ "$pending_count" -gt 0 ]; then
  log "Foundation checks passed; service health is UNVERIFIED (pending checks above)."
fi
