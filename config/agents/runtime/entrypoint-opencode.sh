#!/bin/sh
set -eu
. /usr/local/lib/forge/entrypoint-common.sh

load_secret OPENCODE_SERVER_PASSWORD /run/secrets/opencode_server_password yes
load_secret ANTHROPIC_API_KEY /run/secrets/anthropic_api_key no
export OPENCODE_SERVER_USERNAME="${OPENCODE_SERVER_USERNAME:-forge}"
export OPENCODE_CONFIG_DIR=/etc/forge-agents/opencode
export OPENCODE_DISABLE_AUTOUPDATE=true
configure_git

exec opencode serve --hostname 0.0.0.0 --port 4096
