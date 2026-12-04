#!/usr/bin/env bash
# Runs as root on every start of the obsidian container (linuxserver /custom-cont-init.d hook).
# Idempotent. Prepares the vault for the MCP access path:
#   1. installs the pinned "Local REST API with MCP" plugin, verifying sha256 (fails closed);
#   2. enables it in the vault (community-plugins.json) and seeds its data.json with the API key
#      read from the Docker secret, TLS SANs and a non-loopback binding host;
#   3. registers /vault as the vault Obsidian opens at start;
#   4. on the very first start, turns Restricted mode off (see disable_restricted_mode_once).
# A failure here does not stop the container (linuxserver logs the exit code and continues), but
# the plugin API never comes up, so the compose healthcheck stays unhealthy: fail closed.
set -euo pipefail

PLUGIN_ID="obsidian-local-rest-api"
PLUGIN_VERSION="5.6.0"
RELEASE_BASE_URL="https://github.com/coddingtonbear/obsidian-local-rest-api/releases/download/${PLUGIN_VERSION}"
# Pinned artifact digests of release ${PLUGIN_VERSION}. Changing the version means changing these.
declare -A EXPECTED_SHA256=(
  [main.js]="fbc84c28c35f16f531bfe89c8994e440613bf498bfc96fa747acd32cd653e67e"
  [manifest.json]="0686ebfc418b54ac271ef4f1149079eddd405947614474d5c5dfb3e730b27d6a"
  [styles.css]="86fc3abdee5de4a1b3f2b9b533a0c5483c0fd6c5dbbde244b679a63a7c679e59"
)
# Optional offline source: a directory holding the three release files (still checksum-verified).
PLUGIN_CACHE_DIR="${FORGE_PLUGIN_CACHE_DIR:-/opt/forge-plugin-cache}"

VAULT_DIR="/vault"
OBSIDIAN_CONFIG_DIR="/config/.config/obsidian"
API_KEY_FILE="/run/secrets/obsidian_api_key"
SERVER_PORT=27124
TLS_SUBJECT_ALT_NAMES="obsidian"
VAULT_REGISTRY_ID="a1f0e5c0de000d01"
LOCAL_STORAGE_SEEDER="/opt/forge/seed-local-storage.py"
RUN_UID="${PUID:-911}"
RUN_GID="${PGID:-1000}"

log() { printf '[forge-obsidian] %s\n' "$*"; }
fail() { printf '[forge-obsidian] ERROR: %s\n' "$*" >&2; exit 1; }

plugin_dir="${VAULT_DIR}/.obsidian/plugins/${PLUGIN_ID}"

sha256_of() { sha256sum "$1" | cut -d ' ' -f 1; }

plugin_files_match_pins() {
  local name
  for name in "${!EXPECTED_SHA256[@]}"; do
    [[ -f "${plugin_dir}/${name}" ]] || return 1
    [[ "$(sha256_of "${plugin_dir}/${name}")" == "${EXPECTED_SHA256[${name}]}" ]] || return 1
  done
}

remove_plugin_files() {
  local name
  for name in "${!EXPECTED_SHA256[@]}"; do rm -f "${plugin_dir:?}/${name}"; done
}

fetch_release_file() { # name destination
  local name="$1" destination="$2"
  if [[ -f "${PLUGIN_CACHE_DIR}/${name}" ]]; then
    cp "${PLUGIN_CACHE_DIR}/${name}" "${destination}"
  else
    curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
      --retry 3 --max-time 180 --output "${destination}" "${RELEASE_BASE_URL}/${name}"
  fi
}

install_plugin() {
  local staging name
  staging="$(mktemp -d)"
  trap 'rm -rf "${staging}"' RETURN
  for name in "${!EXPECTED_SHA256[@]}"; do
    fetch_release_file "${name}" "${staging}/${name}" || { remove_plugin_files; fail "could not download ${name}"; }
    if [[ "$(sha256_of "${staging}/${name}")" != "${EXPECTED_SHA256[${name}]}" ]]; then
      remove_plugin_files
      fail "sha256 mismatch for ${name}; refusing to install plugin ${PLUGIN_ID} ${PLUGIN_VERSION}"
    fi
  done
  install -d -m 0755 "${plugin_dir}"
  for name in "${!EXPECTED_SHA256[@]}"; do install -m 0644 "${staging}/${name}" "${plugin_dir}/${name}"; done
  log "installed ${PLUGIN_ID} ${PLUGIN_VERSION} (checksums verified)"
}

enable_plugin_in_vault() {
  local list_file="${VAULT_DIR}/.obsidian/community-plugins.json" updated
  [[ -s "${list_file}" ]] || printf '[]' > "${list_file}"
  updated="$(jq --arg id "${PLUGIN_ID}" 'if index($id) then . else . + [$id] end' "${list_file}")"
  printf '%s\n' "${updated}" > "${list_file}"
}

seed_plugin_settings() {
  local settings_file="${plugin_dir}/data.json" api_key updated
  api_key="$(tr -d '\r\n' < "${API_KEY_FILE}")"
  [[ -n "${api_key}" ]] || fail "${API_KEY_FILE} is empty; run config/knowledge/scripts/generate-secrets.sh"
  [[ -s "${settings_file}" ]] || printf '{}' > "${settings_file}"
  # The key is passed through the environment, never on a command line.
  updated="$(OBSIDIAN_API_KEY="${api_key}" jq \
    --argjson port "${SERVER_PORT}" --arg sans "${TLS_SUBJECT_ALT_NAMES}" \
    '. + {apiKey: env.OBSIDIAN_API_KEY, port: $port, enableSecureServer: true,
          enableInsecureServer: false, bindingHost: "0.0.0.0", subjectAltNames: $sans}' \
    "${settings_file}")"
  (umask 077 && printf '%s\n' "${updated}" > "${settings_file}")
  chmod 600 "${settings_file}"
}

register_vault() {
  local registry_file="${OBSIDIAN_CONFIG_DIR}/obsidian.json" updated
  install -d -m 0755 "${OBSIDIAN_CONFIG_DIR}"
  [[ -s "${registry_file}" ]] || printf '{}' > "${registry_file}"
  updated="$(jq --arg id "${VAULT_REGISTRY_ID}" --arg path "${VAULT_DIR}" \
    '.vaults = ((.vaults // {}) | with_entries(select(.value.path != $path)) | .[$id] = {path: $path, ts: (now * 1000 | floor), open: true})' \
    "${registry_file}")"
  printf '%s\n' "${updated}" > "${registry_file}"
}

# Obsidian's Restricted mode lives in localStorage, not in the vault. On the first start of a fresh
# /config, replace the (empty) profile store with one that has community plugins switched on.
# A marker records that this was done, so later starts never touch the user's profile again.
disable_restricted_mode_once() {
  local marker="/config/.forge-community-plugins-enabled"
  local local_storage_dir="${OBSIDIAN_CONFIG_DIR}/Local Storage/leveldb"
  if [[ -f "${marker}" ]]; then return 0; fi
  rm -rf "${local_storage_dir:?}"
  python3 "${LOCAL_STORAGE_SEEDER}" "${local_storage_dir}" "${VAULT_REGISTRY_ID}"
  : > "${marker}"
  log "community plugins enabled (Restricted mode off) for the first start"
}

[[ -d "${VAULT_DIR}" ]] || fail "${VAULT_DIR} is not mounted"
[[ -r "${API_KEY_FILE}" ]] || fail "secret ${API_KEY_FILE} is not mounted"

install -d -m 0755 "${VAULT_DIR}/.obsidian" "${plugin_dir}"

if plugin_files_match_pins; then
  log "plugin ${PLUGIN_ID} ${PLUGIN_VERSION} already installed and verified"
else
  install_plugin
fi

enable_plugin_in_vault
seed_plugin_settings
register_vault
disable_restricted_mode_once

# Obsidian runs as PUID:PGID; make the vault and its own config writable for it.
if [[ "$(stat -c %u "${VAULT_DIR}")" != "${RUN_UID}" ]]; then chown -R "${RUN_UID}:${RUN_GID}" "${VAULT_DIR}"; fi
chown -R "${RUN_UID}:${RUN_GID}" "${VAULT_DIR}/.obsidian" /config
log "vault prepared"
