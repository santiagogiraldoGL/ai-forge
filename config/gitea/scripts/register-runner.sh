#!/usr/bin/env bash
# Runner registration workflow. Run after `just up` has Gitea healthy:
#   1. creates the runner data directory on the host,
#   2. asks Gitea for an instance-level runner registration token,
#   3. writes it into the runner_registration_token Docker secret file,
#   4. starts the runner, which registers on first start and persists /data/.runner.
# Idempotent: when the runner is already registered nothing is changed (use --force to re-register).
# The token is never printed. Requires the docker CLI on the host (the runner has no socket).
set -euo pipefail

force=0
[[ "${1:-}" == "--force" ]] && force=1

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
compose=(docker compose -p "${FORGE_COMPOSE_PROJECT:-ai-forge}"
  -f "${repo_root}/infra/compose/compose.yaml"
  -f "${repo_root}/infra/compose/compose.scm.yaml")
token_file="${repo_root}/.runtime/secrets/gitea/runner_registration_token"
: "${FORGE_DATA_DIR:?set FORGE_DATA_DIR (absolute host path) in .env or the environment}"
export FORGE_DATA_DIR
runner_dir="${FORGE_DATA_DIR}/scm/runner"

[[ -f "${token_file}" ]] || { echo "missing ${token_file}; run config/gitea/scripts/generate-secrets.sh first" >&2; exit 1; }

gitea_id="$("${compose[@]}" ps -q --status running gitea)"
[[ -n "${gitea_id}" ]] || { echo "gitea is not running; start it first" >&2; exit 1; }
health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "${gitea_id}")"
[[ "${health}" == "healthy" ]] || { echo "gitea is '${health}', expected healthy" >&2; exit 1; }

mkdir -p "${runner_dir}"

if (( force == 0 )) && [[ -s "${runner_dir}/.runner" ]]; then
  echo "runner already registered (${runner_dir}/.runner); use --force to re-register"
  "${compose[@]}" up -d runner
  exit 0
fi
(( force == 1 )) && rm -f "${runner_dir}/.runner"

token="$("${compose[@]}" exec -T gitea gitea actions generate-runner-token | tr -d '\r\n')"
[[ -n "${token}" ]] || { echo "Gitea returned an empty runner token" >&2; exit 1; }

umask 077
# Truncate in place so the running container's bind mount sees the new content.
printf '%s' "${token}" > "${token_file}"
unset token

"${compose[@]}" up -d runner
# run.sh reads the token file once at container start, so a runner that is already up (and
# retrying with an empty token) must be restarted to pick up the new token.
"${compose[@]}" restart runner

for _ in $(seq 1 30); do
  if [[ -s "${runner_dir}/.runner" ]]; then
    echo "runner registered (state in ${runner_dir}/.runner)"
    exit 0
  fi
  sleep 2
done
echo "runner did not register within 60s; check: docker compose logs runner" >&2
exit 1
