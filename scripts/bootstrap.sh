#!/usr/bin/env bash
# just bootstrap: idempotent integration setup.
# Wave 00 ships only the contract: every step is reported as NOT IMPLEMENTED.
# Nothing is initialized, so this must never be read as a successful bootstrap.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_docker_compose
require_env_file
require_docker_daemon

steps="gitea-admin-and-token:W02 gitea-runner-registration:W02 gitea-mcp:W02 authelia-lldap-users:W02 agent-credentials:W02 knowledge-indexing:W02"
for entry in $steps; do
  log "NOT IMPLEMENTED  ${entry%%:*} (planned in wave ${entry##*:})"
done
warn "bootstrap performed 0 steps: all integrations are placeholders in Wave 00."
