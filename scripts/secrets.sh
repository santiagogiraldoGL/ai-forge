#!/usr/bin/env bash
# just secrets [module...]: generate the Docker secrets and state directories of every module.
# A module takes part by shipping config/<module>/scripts/generate-secrets.sh (idempotent, never
# prints secret values); nothing else needs editing. Modules run in alphabetical order and are
# independent: one failing module is reported and the others still run (exit 1 at the end).
# Exit 2 on an unknown module name.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

modules=("$@")
if [ "${#modules[@]}" -eq 0 ]; then
  for script in "${FORGE_ROOT}"/config/*/scripts/generate-secrets.sh; do
    [ -f "$script" ] && modules+=("$(basename "$(dirname "$(dirname "$script")")")")
  done
fi
for module in "${modules[@]}"; do
  [ -f "${FORGE_ROOT}/config/${module}/scripts/generate-secrets.sh" ] \
    || { warn "unknown module '${module}' (no config/${module}/scripts/generate-secrets.sh)"; exit 2; }
done

failed=()
for module in "${modules[@]}"; do
  log "-- config/${module}/scripts/generate-secrets.sh"
  bash "${FORGE_ROOT}/config/${module}/scripts/generate-secrets.sh" || failed+=("$module")
done

for module in ${failed[@]+"${failed[@]}"}; do warn "FAILED  ${module}"; done
[ "${#failed[@]}" -eq 0 ]
