#!/usr/bin/env bash
# Static checks for the SCM module; no Docker daemon or running stack needed (needs the docker CLI
# with the compose plugin). Fails if the overlay does not resolve or violates the module rules.
set -uo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
compose_dir="${repo_root}/infra/compose"
failures=0
fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }
pass() { printf 'PASS  %s\n' "$1"; }

files=(-f "${compose_dir}/compose.yaml")
for overlay in identity scm agents knowledge observability management; do
  [[ -f "${compose_dir}/compose.${overlay}.yaml" ]] && files+=(-f "${compose_dir}/compose.${overlay}.yaml")
done

export FORGE_DATA_DIR="${FORGE_DATA_DIR:-/tmp/forge-data}"
if rendered="$(DOCKHAND_ENCRYPTION_KEY="${DOCKHAND_ENCRYPTION_KEY:-dummy}" GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-dummy}" \
    docker compose "${files[@]}" config 2>&1)"; then pass "all overlays resolve together"; else fail "compose config failed: ${rendered}"; rendered=""; fi

if [[ -n "${rendered}" ]]; then
  grep -q 'docker.sock' <<<"$(docker compose -f "${compose_dir}/compose.yaml" -f "${compose_dir}/compose.scm.yaml" config)" \
    && fail "scm module references a Docker socket" || pass "scm module has no Docker socket"
  grep -qE '^\s+published:' <<<"$(docker compose -f "${compose_dir}/compose.yaml" -f "${compose_dir}/compose.scm.yaml" config)" \
    && fail "scm module publishes a port" || pass "scm module publishes no ports"
  grep -qE 'image: .*:latest$' "${compose_dir}/compose.scm.yaml" && fail "scm module uses :latest" || pass "scm images pinned"
fi

sh -n "${repo_root}/config/gitea/postgres/init/10-gitea-database.sh" && pass "init script parses" || fail "init script syntax"
for script in generate-secrets register-runner; do
  bash -n "${repo_root}/config/gitea/scripts/${script}.sh" && pass "${script}.sh parses" || fail "${script}.sh syntax"
done

if (( failures > 0 )); then echo "${failures} check(s) failed" >&2; exit 1; fi
echo "scm static: all checks passed"
