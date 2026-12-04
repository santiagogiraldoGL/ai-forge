#!/usr/bin/env bash
# Shared helpers for the ai-forge operator scripts. Source this file; do not execute it.
# Names mirror docs/contracts/platform.md.

FORGE_PROJECT_NAME="ai-forge"
FORGE_NETWORKS="ai-forge-edge ai-forge-app ai-forge-exec"
FORGE_VOLUMES="ai-forge-projects ai-forge-vault ai-forge-gitea ai-forge-postgres ai-forge-grafana ai-forge-loki ai-forge-dockhand"

# FORGE_ROOT may be overridden (the script self-tests use a scratch root).
if [ -z "${FORGE_ROOT:-}" ]; then
  FORGE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
FORGE_ENV_FILE="${FORGE_ROOT}/.env"
FORGE_ENV_TEMPLATE="${FORGE_ROOT}/.env.example"
FORGE_COMPOSE_DIR="${FORGE_ROOT}/infra/compose"
FORGE_TERRAFORM_DIR="${FORGE_ROOT}/infra/terraform"
FORGE_RUNTIME_DIR="${FORGE_RUNTIME_DIR:-${FORGE_ROOT}/.runtime}"
FORGE_BACKUP_ROOT="${FORGE_ROOT}/backups"

log()  { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_command() {
  local command_name="$1" hint="$2"
  command -v "$command_name" >/dev/null 2>&1 \
    || die "'${command_name}' is not installed or not on PATH. ${hint}"
}

require_docker_compose() {
  require_command docker "Install Docker Desktop or Docker Engine: https://docs.docker.com/get-docker/"
  docker compose version >/dev/null 2>&1 \
    || die "Docker Compose v2 ('docker compose') is not available. Upgrade Docker or install the compose plugin."
}

require_docker_daemon() {
  require_command docker "Install Docker Desktop or Docker Engine: https://docs.docker.com/get-docker/"
  docker info >/dev/null 2>&1 \
    || die "Docker daemon is not reachable. Start Docker Desktop (or the docker service) and retry."
}

require_env_file() {
  [ -f "$FORGE_ENV_FILE" ] \
    || die "Missing ${FORGE_ENV_FILE}. Run 'just init' to create it from .env.example."
}

require_terraform_config() {
  ls "$FORGE_TERRAFORM_DIR"/*.tf >/dev/null 2>&1 \
    || die "No Terraform configuration in infra/terraform (*.tf). It is delivered by task W00-B; merge it, then retry."
}

require_compose_base() {
  [ -f "${FORGE_COMPOSE_DIR}/compose.yaml" ] \
    || die "Missing infra/compose/compose.yaml. It is delivered by task W00-C; merge it, then retry."
}

# Prints the deterministic ordered Compose file list, one path per line:
# the base file first, then every compose.<domain>.yaml overlay in C-locale
# alphabetical order. Absent overlays are simply not listed.
compose_files() {
  local overlay
  require_compose_base
  printf '%s\n' "${FORGE_COMPOSE_DIR}/compose.yaml"
  for overlay in $(ls "$FORGE_COMPOSE_DIR" 2>/dev/null | LC_ALL=C grep -E '^compose\..+\.yaml$' | LC_ALL=C sort); do
    printf '%s\n' "${FORGE_COMPOSE_DIR}/${overlay}"
  done
}

# Runs docker compose with the fixed project name, env file and file list.
forge_compose() {
  local compose_args=(--project-name "$FORGE_PROJECT_NAME" --env-file "$FORGE_ENV_FILE")
  local file
  while IFS= read -r file; do
    compose_args+=(-f "$file")
  done < <(compose_files)
  docker compose "${compose_args[@]}" "$@"
}

# Reads KEY from .env without sourcing it (never executes .env content).
env_value() {
  local key="$1"
  [ -f "$FORGE_ENV_FILE" ] || return 0
  { grep -E "^${key}=" "$FORGE_ENV_FILE" || true; } | tail -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'
}

resource_exists() { # kind (network|volume) name
  docker "$1" inspect "$2" >/dev/null 2>&1
}
