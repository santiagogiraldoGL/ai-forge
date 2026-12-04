#!/usr/bin/env bash
# Create the identity module's secret files under .runtime/secrets/identity/ (Git-ignored).
# Idempotent: existing files are never overwritten. Secret values are never printed.
set -euo pipefail

command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
secrets_dir="${repo_root}/.runtime/secrets/identity"
secret_names=(
  lldap_jwt_secret
  lldap_key_seed
  lldap_admin_password
  authelia_ldap_bind_password
  authelia_session_secret
  authelia_storage_encryption_key
  authelia_reset_password_jwt_secret
)

umask 077
mkdir -p "${secrets_dir}"
for name in "${secret_names[@]}"; do
  target="${secrets_dir}/${name}"
  if [[ -s "${target}" ]]; then
    echo "exists   ${name}"
    continue
  fi
  # 48 hex characters from 24 random bytes (no trailing newline, safe in env/TOML).
  # openssl avoids the `tr < /dev/urandom | head` SIGPIPE failure under pipefail on macOS.
  openssl rand -hex 24 | tr -d '\n' > "${target}"
  chmod 600 "${target}"
  echo "created  ${name}"
done
