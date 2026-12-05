#!/usr/bin/env bash
# Create the knowledge module's secret files under .runtime/secrets/knowledge/ (Git-ignored).
# Idempotent: existing non-empty files are never overwritten. Secret values are never printed.
#
#   obsidian_api_key                          generated here (random, 48 hex characters)
#   obsidian_gui_password                     fixed `forge` (the image login is CUSTOM_USER=forge, so
#                                             username = password). Deliberately weak: throwaway local
#                                             exercise stack, every port is published on 127.0.0.1
#                                             only. Always rewritten, so an older random value converges.
#   pageindex_llm_api_key                     taken from $PAGEINDEX_LLM_API_KEY if set, else left
#                                             empty (indexing fails clearly; everything else works)
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
secrets_dir="${repo_root}/.runtime/secrets/knowledge"

# The directory is private (0700). Files are 0644 so the unprivileged container user (pageindex) and
# the root init of the obsidian container can read the bind-mounted secret on Linux hosts, where
# Docker keeps host ownership for file secrets.
umask 077
mkdir -p "${secrets_dir}"

write_secret() { # name value
  local target="${secrets_dir}/$1"
  if [[ -s "${target}" ]]; then echo "exists   $1"; return; fi
  if [[ -z "$2" ]]; then : > "${target}"; chmod 644 "${target}"; echo "empty    $1 (set it before use)"; return; fi
  printf '%s' "$2" > "${target}"; chmod 644 "${target}"; echo "created  $1"
}

# openssl avoids `tr </dev/urandom | head`, which dies of SIGPIPE under pipefail on macOS.
random_secret() { openssl rand -hex 24 | tr -d '\n'; }

write_secret obsidian_api_key "$( [[ -s "${secrets_dir}/obsidian_api_key" ]] || random_secret )"
printf '%s' "forge" > "${secrets_dir}/obsidian_gui_password"; chmod 644 "${secrets_dir}/obsidian_gui_password"
echo "fixed    obsidian_gui_password (login forge / forge)"
write_secret pageindex_llm_api_key "${PAGEINDEX_LLM_API_KEY:-}"

# Host data directories, when FORGE_DATA_DIR is exported (see the README for ownership).
if [[ -n "${FORGE_DATA_DIR:-}" && "${FORGE_DATA_DIR}" == /* ]]; then
  mkdir -p "${FORGE_DATA_DIR}/knowledge/obsidian-config" "${FORGE_DATA_DIR}/knowledge/pageindex"
  echo "ready    ${FORGE_DATA_DIR}/knowledge/{obsidian-config,pageindex}"
else
  echo "skipped  data directories (export an absolute FORGE_DATA_DIR to create them)"
fi
