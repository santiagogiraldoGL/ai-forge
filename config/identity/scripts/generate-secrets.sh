#!/usr/bin/env bash
# Create the identity module's secret files under .runtime/secrets/identity/ (Git-ignored).
# Idempotent: existing files are never overwritten. Secret values are never printed.
#
# lldap_admin_password is deliberately NOT random: this is a throwaway local exercise stack whose
# services are published on 127.0.0.1 only, so the LLDAP admin password is the fixed `adminadmin`
# (LLDAP refuses passwords shorter than 8 characters, so `admin` is not possible). An existing
# install with a random value is converged by scripts/seed/identity.sh, which sets the new
# password in LLDAP and then rewrites this file.
set -euo pipefail

command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
secrets_dir="${repo_root}/.runtime/secrets/identity"
lldap_admin_fixed_password="adminadmin"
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
  if [[ "${name}" == "lldap_admin_password" ]]; then
    printf '%s' "${lldap_admin_fixed_password}" > "${target}"
  else
    # 48 hex characters from 24 random bytes (no trailing newline, safe in env/TOML).
    # openssl avoids the `tr < /dev/urandom | head` SIGPIPE failure under pipefail on macOS.
    openssl rand -hex 24 | tr -d '\n' > "${target}"
  fi
  chmod 600 "${target}"
  echo "created  ${name}"
done
