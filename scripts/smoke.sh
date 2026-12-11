#!/usr/bin/env bash
# just smoke [module...]: run the smoke tests under tests/smoke/<module>/*.sh (lib.sh is a helper,
# never run). With no module every module runs. Exit status is 1 when any script fails, 2 on a bad
# module name. Live tests need the stack up (`just up`); the static ones do not.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

smoke_dir="${FORGE_ROOT}/tests/smoke"
modules=("$@")
if [ "${#modules[@]}" -eq 0 ]; then
  for dir in "$smoke_dir"/*/; do [ -d "$dir" ] && modules+=("$(basename "$dir")"); done
fi
for module in "${modules[@]}"; do
  [ -d "${smoke_dir}/${module}" ] || { warn "unknown module '${module}' (see tests/smoke/)"; exit 2; }
done

failed=()
for module in "${modules[@]}"; do
  while IFS= read -r script; do
    relative="${script#"${FORGE_ROOT}"/}"
    log "-- ${relative}"
    if bash "$script"; then log "   exit=0"; else log "   exit=$?"; failed+=("$relative"); fi
  done < <(find "${smoke_dir}/${module}" -type f -name '*.sh' ! -name 'lib.sh' | LC_ALL=C sort)
done

if [ "${#failed[@]}" -eq 0 ]; then
  log "Smoke result: ALL PASSED"
else
  log "Smoke result: FAILURES"
  for script in "${failed[@]}"; do log "FAILED  ${script}"; done
  exit 1
fi
