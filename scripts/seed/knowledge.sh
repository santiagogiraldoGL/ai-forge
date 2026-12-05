#!/usr/bin/env bash
# Knowledge seed (phase 3): removes the Obsidian container's own web login so Authelia (forge-admins,
# vault.forge.localhost) is the only gate. The linuxserver/obsidian image turns Selkies Basic Auth on
# whenever CUSTOM_USER / PASSWORD (FILE__PASSWORD) is set; compose.knowledge.yaml no longer sets them.
# A container created earlier still carries that env (it is fixed at creation), so it is recreated
# here once from the compose files; afterwards this is a no-op. Port 3000 is never published and the
# REST/MCP key (obsidian_api_key) is never touched.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# True when the container's environment still configures the web login (CUSTOM_USER, PASSWORD or
# FILE__PASSWORD). Reads the container configuration only.
obsidian_has_gui_login() { # container id
  docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$1" \
    | grep -qE '^(CUSTOM_USER|PASSWORD|FILE__PASSWORD)='
}

seed_knowledge() {
  local cid
  require_seed_tools
  seed_step "Knowledge (Obsidian web UI without its own login)"
  seed_wait_healthy obsidian 180
  cid="$(seed_container obsidian)"
  [ -n "$cid" ] || die "obsidian is not running"
  if ! obsidian_has_gui_login "$cid"; then
    seed_ok "obsidian has no login of its own (Authelia is the only gate)"
    return 0
  fi
  forge_compose up -d --force-recreate --no-deps obsidian >/dev/null 2>&1 || die "could not recreate obsidian"
  seed_wait_healthy obsidian 180
  cid="$(seed_container obsidian)"
  [ -n "$cid" ] || die "obsidian is not running after the recreate"
  ! obsidian_has_gui_login "$cid" || die "obsidian still has a login configured after the recreate"
  seed_made "obsidian recreated without its own web login"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_knowledge
fi
