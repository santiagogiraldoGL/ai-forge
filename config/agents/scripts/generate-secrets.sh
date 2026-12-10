#!/usr/bin/env bash
# Create the agents module's secret files under .runtime/secrets/agents/ (Git-ignored).
# Idempotent: existing non-empty files are never overwritten. Secret values are never printed.
#
#   opencode_server_password, claude_api_token   generated here (random)
#   anthropic_api_key                            taken from $ANTHROPIC_API_KEY if set, else left empty
#   gitea_worker_token                           taken from $FORGE_GITEA_WORKER_TOKEN if set, else left empty
#
# Empty optional secrets keep the services up but disable model calls / git pushes; the Gitea
# worker token is created by the Wave 02 bootstrap, the Anthropic key is supplied by the operator.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
secrets_dir="${repo_root}/.runtime/secrets/agents"

umask 077   # directory is private (0700); files are 0644 so the unprivileged container user (uid 10001) can read the bind-mounted secret on Linux
mkdir -p "${secrets_dir}"

write_secret() { # name value
  local target="${secrets_dir}/$1"
  if [[ -s "${target}" ]]; then echo "exists   $1"; return; fi
  if [[ -z "$2" ]]; then : > "${target}"; chmod 644 "${target}"; echo "empty    $1 (set it before use)"; return; fi
  printf '%s' "$2" > "${target}"; chmod 644 "${target}"; echo "created  $1"
}

random_token() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 48; }

# Persistent home for an OAuth login (`docker exec -it <claude-api> claude auth login`), mounted at
# /home/agent/.claude. The parent is private (0700); the directory itself is writable for the
# unprivileged container user (uid 10001). It stays empty unless someone logs in.
auth_dir="${repo_root}/.runtime/agents/claude-auth"
mkdir -p "${auth_dir}"
chmod 700 "$(dirname "${auth_dir}")"
chmod 777 "${auth_dir}"
echo "ready    agents/claude-auth (empty until 'claude auth login')"

write_secret opencode_server_password "$( [[ -s "${secrets_dir}/opencode_server_password" ]] || random_token )"
write_secret claude_api_token "$( [[ -s "${secrets_dir}/claude_api_token" ]] || random_token )"
write_secret anthropic_api_key "${ANTHROPIC_API_KEY:-}"
write_secret gitea_worker_token "${FORGE_GITEA_WORKER_TOKEN:-}"
