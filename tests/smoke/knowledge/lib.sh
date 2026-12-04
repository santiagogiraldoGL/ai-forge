#!/usr/bin/env bash
# Shared helpers for knowledge smoke tests. Source, do not execute.
# Every check fails closed: a missing container or unreachable daemon is a failure, never a pass.
set -uo pipefail

FORGE_COMPOSE_PROJECT="${FORGE_COMPOSE_PROJECT:-ai-forge}"
FORGE_VAULT_VOLUME="${FORGE_VAULT_VOLUME:-ai-forge-vault}"
KNOWLEDGE_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
KNOWLEDGE_SECRETS_DIR="${KNOWLEDGE_SECRETS_DIR:-${KNOWLEDGE_REPO_ROOT}/.runtime/secrets/knowledge}"
failures=0

fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }
pass() { printf 'PASS  %s\n' "$1"; }

require_docker() {
  command -v docker >/dev/null 2>&1 || { echo "FAIL  docker not installed" >&2; exit 1; }
  docker info >/dev/null 2>&1 || { echo "FAIL  docker daemon not reachable" >&2; exit 1; }
}

# Prints the container ID of a running compose service, or nothing.
service_container() {
  docker ps -q \
    --filter "label=com.docker.compose.project=${FORGE_COMPOSE_PROJECT}" \
    --filter "label=com.docker.compose.service=$1" \
    --filter "status=running" | head -n 1
}

# Usage: require_service <variable-name> <compose-service>. Exits the script if not running.
require_service() {
  local id
  id="$(service_container "$2")"
  if [ -z "${id}" ]; then printf 'FAIL  service %s is not running\n' "$2" >&2; exit 1; fi
  printf -v "$1" '%s' "${id}"
}

finish() {
  if [ "${failures}" -ne 0 ]; then printf '%s check(s) failed\n' "${failures}" >&2; exit 1; fi
  echo "all checks passed"
}
