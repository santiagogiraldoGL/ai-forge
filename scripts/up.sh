#!/usr/bin/env bash
# just up: start the Compose service group using the deterministic file list.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_docker_compose
require_env_file
require_compose_base
require_docker_daemon

missing=""
for network in $FORGE_NETWORKS; do
  resource_exists network "$network" || missing="${missing} ${network}"
done
for volume in $FORGE_VOLUMES; do
  resource_exists volume "$volume" || missing="${missing} ${volume}"
done
[ -z "$missing" ] \
  || die "Terraform-managed resources not found:${missing}. Run 'just provision' first."

log "Compose files (in order):"
compose_files | sed "s#^${FORGE_ROOT}/#  #"
forge_compose up -d --remove-orphans
log "up complete. Run 'just doctor' to check status (service checks are placeholders until Wave 01)."
