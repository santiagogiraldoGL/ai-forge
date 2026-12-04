#!/bin/sh
set -eu
. /usr/local/lib/forge/entrypoint-common.sh

load_secret FORGE_CLAUDE_API_TOKEN /run/secrets/claude_api_token yes
load_secret ANTHROPIC_API_KEY /run/secrets/anthropic_api_key no
export DISABLE_AUTOUPDATER=1
configure_git

exec node /opt/forge/claude-api-server.mjs
