#!/usr/bin/env bash
# Shared helpers for scripts/seed/*.sh. Source this file; do not execute it.
# Builds on scripts/lib.sh (compose helpers, FORGE_ROOT, FORGE_RUNTIME_DIR override).
# Secret values are never printed; they travel through files and stdin only.

SEED_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib.sh
. "${SEED_DIR}/../lib.sh"

SEED_SECRETS_DIR="${FORGE_RUNTIME_DIR}/secrets/seed"
FORGE_HTTPS_PORT="${FORGE_HTTPS_PORT:-$(env_value FORGE_HTTPS_PORT)}"
FORGE_HTTPS_PORT="${FORGE_HTTPS_PORT:-8443}"
FORGE_BIND_ADDRESS="${FORGE_BIND_ADDRESS:-$(env_value FORGE_BIND_ADDRESS)}"
FORGE_BIND_ADDRESS="${FORGE_BIND_ADDRESS:-127.0.0.1}"

seed_step() { printf '\n-- %s\n' "$*"; }
seed_ok()   { printf '   ok      %s\n' "$*"; }
seed_made() { printf '   created %s\n' "$*"; }

# Exports every NAME=VALUE pair of .env (parsed, never sourced) so scripts that call docker
# compose without --env-file (config/gitea/scripts/register-runner.sh) see the same values.
seed_export_env() {
  local line name value
  [ -f "$FORGE_ENV_FILE" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || continue
    name="${line%%=*}"; value="${line#*=}"
    value="${value%\"}"; value="${value#\"}"
    export "${name}=${value}"
  done < "$FORGE_ENV_FILE"
}

# Replaces or appends NAME in .env without echoing the value. Writes through symlinks.
seed_set_env() { # NAME VALUE
  local name="$1" value="$2" tmp line
  tmp="$(mktemp)"
  if grep -q "^${name}=" "$FORGE_ENV_FILE"; then
    while IFS= read -r line || [ -n "$line" ]; do
      if [[ "$line" == "${name}="* ]]; then printf '%s=%s\n' "$name" "$value"; else printf '%s\n' "$line"; fi
    done < "$FORGE_ENV_FILE" > "$tmp"
  else
    cat "$FORGE_ENV_FILE" > "$tmp"; printf '%s=%s\n' "$name" "$value" >> "$tmp"
  fi
  cat "$tmp" > "$FORGE_ENV_FILE"; rm -f "$tmp"
  chmod 600 "$FORGE_ENV_FILE" 2>/dev/null || true
  printf '   set     %s in .env\n' "$name"
}

# Path of a generated seed secret (passwords/tokens created by the seed scripts).
seed_secret_path() { printf '%s/%s' "$SEED_SECRETS_DIR" "$1"; }

seed_read_secret() { # file path -> stdout (no trailing newline handling needed: files hold no newline)
  [ -s "$1" ] || die "secret file missing or empty: ${1#"$FORGE_ROOT"/}"
  cat "$1"
}

# Creates a random password once (24 alphanumeric characters); an existing file is kept.
seed_ensure_password() { # name
  local path; path="$(seed_secret_path "$1")"
  mkdir -p "$SEED_SECRETS_DIR"; chmod 700 "$SEED_SECRETS_DIR"
  if [ -s "$path" ]; then return 0; fi
  ( umask 077; openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-24 | tr -d '\n' > "$path" )
  [ -s "$path" ] || die "could not generate password ${1}"
}

seed_write_secret() { # name  (value on stdin)
  local path; path="$(seed_secret_path "$1")"
  mkdir -p "$SEED_SECRETS_DIR"; chmod 700 "$SEED_SECRETS_DIR"
  ( umask 077; tr -d '\r\n' > "$path" )
}

seed_container() { # compose service -> running container id (empty when absent)
  forge_compose ps -q --status running "$1" 2>/dev/null | head -n 1
}

seed_wait_healthy() { # service timeout_seconds
  local service="$1" timeout="${2:-120}" cid state waited=0
  while [ "$waited" -lt "$timeout" ]; do
    cid="$(seed_container "$service")"
    if [ -n "$cid" ]; then
      state="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}running{{end}}' "$cid" 2>/dev/null || true)"
      [ "$state" = "healthy" ] || [ "$state" = "running" ] && return 0
    fi
    sleep 3; waited=$((waited + 3))
  done
  die "${service} did not become healthy within ${timeout}s"
}

require_seed_tools() {
  require_docker_compose
  require_docker_daemon
  require_command jq "Install jq (brew install jq)."
  require_command openssl "Install openssl."
  require_env_file
}
