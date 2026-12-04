#!/bin/sh
# Sourced by the agent entrypoints. Turns Docker secret files into environment variables for
# the one process that needs them. Secret values are never printed.

# load_secret ENV_NAME FILE REQUIRED(yes|no)
load_secret() {
  _name="$1"; _file="$2"; _required="$3"
  if [ -s "$_file" ]; then
    _value="$(cat "$_file")"
    export "$_name=$_value"
    return 0
  fi
  if [ "$_required" = "yes" ]; then
    echo "fatal: required secret file $_file is missing or empty" >&2
    exit 78
  fi
  echo "warning: optional secret file $_file is empty; related features are disabled" >&2
}

# Git identity and credentials for the scoped worker token, injected via GIT_CONFIG_* so the
# read-only root filesystem needs no .gitconfig. The helper only answers for the Gitea host.
configure_git() {
  _gitea_url="${FORGE_GITEA_INTERNAL_URL:-http://gitea:3000}"
  export GIT_CONFIG_COUNT=4
  export GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'
  export GIT_CONFIG_KEY_1=user.name GIT_CONFIG_VALUE_1="${FORGE_AGENT_GIT_NAME:-forge-agent}"
  export GIT_CONFIG_KEY_2=user.email GIT_CONFIG_VALUE_2="${FORGE_AGENT_GIT_EMAIL:-forge-agent@forge.localhost}"
  if [ -s /run/secrets/gitea_worker_token ]; then
    export GIT_CONFIG_KEY_3="credential.${_gitea_url}.helper"
    export GIT_CONFIG_VALUE_3='!f() { echo username=forge-worker; echo "password=$(cat /run/secrets/gitea_worker_token)"; }; f'
  else
    export GIT_CONFIG_COUNT=3
  fi
}
