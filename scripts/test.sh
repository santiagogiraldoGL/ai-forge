#!/usr/bin/env bash
# just test: run available validations and report what is not implemented.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

failures=0
run_step() {
  local label="$1"; shift
  log "== ${label}"
  if "$@"; then log "PASS     ${label}"; else log "FAIL     ${label}"; failures=$((failures + 1)); fi
}

validate_terraform() {
  terraform -chdir="$FORGE_TERRAFORM_DIR" fmt -check -recursive \
    && terraform -chdir="$FORGE_TERRAFORM_DIR" init -backend=false -input=false >/dev/null \
    && terraform -chdir="$FORGE_TERRAFORM_DIR" validate
}

validate_compose() {
  forge_compose config --quiet
}

run_step "operator script self-tests" bash "${FORGE_ROOT}/scripts/tests/run.sh"
run_step "CMS example template static checks" bash "${FORGE_ROOT}/tests/template/cms-example/static.sh"

if ls "$FORGE_TERRAFORM_DIR"/*.tf >/dev/null 2>&1 && command -v terraform >/dev/null 2>&1; then
  run_step "terraform fmt/validate" validate_terraform
else
  log "SKIPPED  terraform validate (infra/terraform or terraform missing)"
fi

if [ -f "${FORGE_COMPOSE_DIR}/compose.yaml" ] && [ -f "$FORGE_ENV_FILE" ] && docker compose version >/dev/null 2>&1; then
  run_step "compose config" validate_compose
else
  log "SKIPPED  compose config (needs compose.yaml, .env and docker compose)"
fi

log "NOT IMPLEMENTED  service smoke, integration and factory end-to-end tests (later waves)"
[ "$failures" -eq 0 ] || exit 1
