#!/usr/bin/env bash
# just plan: format check, validate and preview Terraform changes. Changes nothing.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_command terraform "brew install terraform"
require_terraform_config

log "terraform fmt -check"
terraform -chdir="$FORGE_TERRAFORM_DIR" fmt -check -recursive \
  || die "Terraform files are not formatted. Run: terraform -chdir=infra/terraform fmt -recursive"

log "terraform init"
terraform -chdir="$FORGE_TERRAFORM_DIR" init -input=false

log "terraform validate"
terraform -chdir="$FORGE_TERRAFORM_DIR" validate

require_docker_daemon
log "terraform plan (preview only)"
terraform -chdir="$FORGE_TERRAFORM_DIR" plan -input=false
