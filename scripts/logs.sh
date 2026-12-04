#!/usr/bin/env bash
# just logs [service ...]: print recent logs; follow with FORGE_LOGS_FOLLOW=1.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_docker_compose
require_env_file
require_compose_base
require_docker_daemon

follow_args=()
[ "${FORGE_LOGS_FOLLOW:-0}" = "1" ] && follow_args+=(--follow)
forge_compose logs --tail "${FORGE_LOGS_TAIL:-200}" ${follow_args[@]+"${follow_args[@]}"} "$@"
