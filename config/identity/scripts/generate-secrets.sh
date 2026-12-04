#!/usr/bin/env bash
# Create the identity module's secret files under .runtime/secrets/identity/ (Git-ignored).
# Idempotent: existing files are never overwritten. Secret values are never printed.
set -euo pipefail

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
  # 48 random bytes, URL-safe alphanumerics only (no trailing newline, safe in env/TOML).
  LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 48 > "${target}"
  chmod 600 "${target}"
  echo "created  ${name}"
done
