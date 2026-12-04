#!/usr/bin/env bash
# Create the SCM module's secret files under .runtime/secrets/gitea/ (Git-ignored).
# Idempotent: existing non-empty files are never overwritten. Secret values are never printed.
# The runner registration token file is created empty; register-runner.sh fills it.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
secrets_dir="${repo_root}/.runtime/secrets/gitea"
secret_names=(postgres_password gitea_db_password gitea_secret_key)

umask 077
mkdir -p "${secrets_dir}"
chmod 700 "${secrets_dir}"
for name in "${secret_names[@]}"; do
  target="${secrets_dir}/${name}"
  if [[ -s "${target}" ]]; then
    echo "exists   ${name}"
    continue
  fi
  # 48 hex characters (safe in env, SQL and ini), no trailing newline. openssl avoids the
  # SIGPIPE failure that `tr < /dev/urandom | head` causes under `set -o pipefail`.
  printf '%s' "$(openssl rand -hex 24)" > "${target}"
  # Readable by the container users (postgres, gitea); the 0700 directory restricts host access.
  chmod 644 "${target}"
  echo "created  ${name}"
done

token_file="${secrets_dir}/runner_registration_token"
if [[ -e "${token_file}" ]]; then
  echo "exists   runner_registration_token"
else
  : > "${token_file}"
  chmod 600 "${token_file}"
  echo "created  runner_registration_token (empty; run register-runner.sh)"
fi
