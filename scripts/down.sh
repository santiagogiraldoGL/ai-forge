#!/usr/bin/env bash
# just down: stop and remove containers; named volumes and networks are retained.
# Deliberately accepts no arguments so volume removal flags cannot be passed through.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 0 ] || die "'just down' takes no arguments; it never removes volumes. Use Terraform for deliberate teardown."
require_docker_compose
require_env_file
require_compose_base
require_docker_daemon

forge_compose down --remove-orphans
log "down complete. Persistent volumes and networks were retained."
