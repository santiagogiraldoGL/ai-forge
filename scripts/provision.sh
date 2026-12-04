#!/usr/bin/env bash
# just provision [resource-address ...]: apply Terraform-managed Docker primitives.
# Arguments are Terraform resource addresses (passed as -target). Prompts for approval
# unless FORGE_AUTO_APPROVE=1. Nothing here ever destroys resources.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_command terraform "brew install terraform"
require_terraform_config
require_docker_daemon

target_args=()
for address in "$@"; do
  case "$address" in
    -*) die "Unexpected option '${address}'. Pass Terraform resource addresses only, e.g. 'just provision docker_network.edge'." ;;
  esac
  target_args+=("-target=${address}")
done

approve_args=()
[ "${FORGE_AUTO_APPROVE:-0}" = "1" ] && approve_args+=(-auto-approve)

terraform -chdir="$FORGE_TERRAFORM_DIR" init -input=false
terraform -chdir="$FORGE_TERRAFORM_DIR" apply -input=false \
  ${target_args[@]+"${target_args[@]}"} ${approve_args[@]+"${approve_args[@]}"}
