#!/usr/bin/env bash
# Knowledge seed (phase 3): makes the Obsidian GUI login fixed (forge / forge). The image login is
# CUSTOM_USER=forge (compose.knowledge.yaml) with the password read from the obsidian_gui_password
# secret, which config/knowledge/scripts/generate-secrets.sh also writes. This is a deliberately weak
# login for a throwaway local exercise stack (127.0.0.1 only). The container reads the secret once
# at start, so a stack that started with an older random password is recreated here to converge.
# The Obsidian REST API key stays random and is never touched.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

OBSIDIAN_GUI_PASSWORD_FILE="${FORGE_RUNTIME_DIR}/secrets/knowledge/obsidian_gui_password"

# True when the running container applied the fixed password (the secret is exported to PASSWORD at start).
obsidian_gui_password_applied() { # container id
  printf '%s' "$OBSIDIAN_FIXED_GUI_PASSWORD" | docker exec -i "$1" sh -c \
    'read -r expected; [ "$(cat /run/s6/container_environment/PASSWORD 2>/dev/null)" = "$expected" ]'
}

seed_knowledge() {
  local cid
  require_seed_tools
  seed_step "Knowledge (Obsidian GUI login ${OBSIDIAN_FIXED_GUI_USER})"
  mkdir -p "$(dirname "$OBSIDIAN_GUI_PASSWORD_FILE")"
  if [ ! -s "$OBSIDIAN_GUI_PASSWORD_FILE" ] || [ "$(cat "$OBSIDIAN_GUI_PASSWORD_FILE")" != "$OBSIDIAN_FIXED_GUI_PASSWORD" ]; then
    ( umask 077; printf '%s' "$OBSIDIAN_FIXED_GUI_PASSWORD" > "$OBSIDIAN_GUI_PASSWORD_FILE" )
    chmod 644 "$OBSIDIAN_GUI_PASSWORD_FILE"
    seed_made "obsidian_gui_password secret file"
  fi
  seed_wait_healthy obsidian 180
  cid="$(seed_container obsidian)"
  [ -n "$cid" ] || die "obsidian is not running"
  if obsidian_gui_password_applied "$cid"; then
    seed_ok "obsidian GUI login ${OBSIDIAN_FIXED_GUI_USER} (password applied)"
    return 0
  fi
  forge_compose up -d --force-recreate --no-deps obsidian >/dev/null 2>&1 || die "could not recreate obsidian"
  seed_wait_healthy obsidian 180
  cid="$(seed_container obsidian)"
  obsidian_gui_password_applied "$cid" || die "obsidian did not pick up the fixed GUI password"
  seed_made "obsidian recreated with the fixed GUI password"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_knowledge
fi
