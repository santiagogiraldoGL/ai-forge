#!/usr/bin/env bash
# Dockhand seed (phase 3): registers the Docker environment "ai-forge" pointing at the read-only
# docker-socket-proxy (tcp://docker-socket-proxy:2375, plain HTTP on the private docker-api
# network) through Dockhand's own API, then checks that containers are listed.
# Dockhand authentication stays disabled by design: the UI is only reachable through Traefik
# behind Authelia (forge-admins). Idempotent: an existing environment of that name is kept.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

DOCKHAND_ENV_NAME="ai-forge"
DOCKHAND_LOCAL_URL="http://127.0.0.1:3000"

dockhand_get() { # path -> body
  docker exec "$DOCKHAND_CID" curl -fsS -m 20 "${DOCKHAND_LOCAL_URL}$1"
}

dockhand_key_bytes() { printf '%s' "$1" | openssl base64 -d -A 2>/dev/null | wc -c | tr -d ' '; }

# Dockhand starts with any ENCRYPTION_KEY but cannot store a secret (git credential, stack variable)
# unless it is base64 of exactly 32 bytes. Earlier workshop runs generated 64 hex characters, which
# decodes to 48 bytes. Such a key never encrypted anything, so it is replaced in place; a valid key is
# never touched (replacing it would make stored credentials unreadable).
dockhand_ensure_encryption_key() {
  local key; key="$(env_value DOCKHAND_ENCRYPTION_KEY)"
  if [ -n "$key" ] && [ "$(dockhand_key_bytes "$key")" = "32" ]; then seed_ok "Dockhand encryption key (32 bytes)"; return 0; fi
  key="$(openssl rand -base64 32)"
  seed_set_env DOCKHAND_ENCRYPTION_KEY "$key"
  # seed_export_env put the old value in this process's environment, and the environment wins over --env-file.
  export DOCKHAND_ENCRYPTION_KEY="$key"
  forge_compose up -d --force-recreate --no-deps dockhand >/dev/null 2>&1 || die "could not recreate dockhand with the new encryption key"
  seed_wait_healthy dockhand 120
  seed_made "Dockhand encryption key replaced (the old value was not 32 bytes)"
}

seed_dockhand() {
  local environments environment_id containers
  require_seed_tools
  seed_export_env
  seed_step "Dockhand"
  seed_wait_healthy dockhand 120
  dockhand_ensure_encryption_key
  DOCKHAND_CID="$(seed_container dockhand)"
  [ -n "$DOCKHAND_CID" ] || die "dockhand is not running"

  environments="$(dockhand_get /api/environments)" || die "Dockhand API is not reachable"
  environment_id="$(printf '%s' "$environments" | jq -r --arg name "$DOCKHAND_ENV_NAME" '.[] | select(.name == $name) | .id' | head -n 1)"
  if [ -n "$environment_id" ]; then
    seed_ok "environment ${DOCKHAND_ENV_NAME} (id ${environment_id})"
  else
    environment_id="$(docker exec "$DOCKHAND_CID" curl -fsS -m 20 -X POST -H 'Content-Type: application/json' \
      -d "{\"name\":\"${DOCKHAND_ENV_NAME}\",\"connectionType\":\"direct\",\"host\":\"docker-socket-proxy\",\"port\":2375,\"protocol\":\"http\"}" \
      "${DOCKHAND_LOCAL_URL}/api/environments" | jq -r '.id')" || die "creating the Dockhand environment failed"
    [ -n "$environment_id" ] && [ "$environment_id" != "null" ] || die "Dockhand returned no environment id"
    seed_made "environment ${DOCKHAND_ENV_NAME} (id ${environment_id})"
  fi

  containers="$(dockhand_get "/api/containers?env=${environment_id}" | jq 'length')" || die "Dockhand could not list containers"
  [ "${containers:-0}" -gt 0 ] || die "Dockhand environment ${DOCKHAND_ENV_NAME} lists no containers"
  seed_ok "Dockhand lists ${containers} containers through the socket proxy"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_dockhand
fi
