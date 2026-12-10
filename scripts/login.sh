#!/usr/bin/env bash
# just login: sign the claude-api agent container in with an OAuth account instead of an API key.
#
#   just login           interactive `claude auth login`: open the printed URL, paste the code back
#   just login status    the container's sign-in state, and what the agents API reports (llm_configured)
#   just login logout    sign out (removes the stored credential)
#   just login openchamber [status]   sign OpenChamber's OpenCode in (plugin opencode-claude-auth)
#
# The login is stored in .runtime/agents/claude-auth (bind-mounted at /home/agent/.claude), so it
# survives restarts. The host's own Claude profile is never mounted. See config/agents/README.md.
# OpenChamber has its own login in .runtime/openchamber/claude (config/openchamber/README.md).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() { sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

openchamber_login_dir="${FORGE_ROOT}/.runtime/openchamber/claude"

# OpenChamber's image has no claude CLI, so the login runs in a one-off container of the claude-agent
# image (already built by the agents module) that writes .credentials.json into the directory
# OpenChamber mounts at /home/openchamber/.claude. uid 1000 matches the OpenChamber image user.
openchamber_login() {
  case "${1:-login}" in
    status)
      if [ -s "${openchamber_login_dir}/.credentials.json" ]; then
        log "OpenChamber Claude login: signed in (.runtime/openchamber/claude/.credentials.json)"
      else
        die "OpenChamber Claude login: not signed in. Run: just login openchamber"
      fi
      ;;
    login)
      [ -t 0 ] && [ -t 1 ] || die "the OAuth login is interactive and needs a terminal. Run it from your own shell (inside Claude Code: ! just login openchamber)"
      require_docker_daemon
      local image
      image="$(grep -hoE 'ai-forge/claude-agent:[0-9][0-9.]*' "${FORGE_COMPOSE_DIR}/compose.agents.yaml" | head -n 1)"
      [ -n "$image" ] || die "cannot find the ai-forge/claude-agent image in compose.agents.yaml"
      docker image inspect "$image" >/dev/null 2>&1 || die "image ${image} is not built yet. Build it first: just up"
      mkdir -p "${openchamber_login_dir}" && chmod 777 "${openchamber_login_dir}"
      log "Signing OpenChamber in. Open the URL that is printed, sign in, and paste the code back here."
      log "Use an account whose terms allow this use (config/openchamber/README.md). Revoke by deleting .runtime/openchamber/claude/.credentials.json."
      docker run --rm -it --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges:true \
        --entrypoint claude -e HOME=/tmp -e CLAUDE_CONFIG_DIR=/home/openchamber/.claude \
        -v "${openchamber_login_dir}:/home/openchamber/.claude" "$image" auth login
      [ -s "${openchamber_login_dir}/.credentials.json" ] || die "login did not complete: no credentials were written"
      log "Done. In OpenChamber: connect Anthropic, then 'Import Claude Code subscription'."
      ;;
    *) usage >&2; die "unknown action '$1'. usage: just login openchamber [status]" ;;
  esac
}

if [ "${1:-}" = "openchamber" ]; then
  [ "$#" -le 2 ] || { usage >&2; die "usage: just login openchamber [status]"; }
  openchamber_login "${2:-login}"
  exit 0
fi

[ "$#" -le 1 ] || { usage >&2; die "usage: just login [status|logout]"; }
action="${1:-login}"
case "$action" in
  login|status|logout) ;;
  *) usage >&2; die "unknown action '${action}'. usage: just login [status|logout|openchamber]" ;;
esac

require_docker_compose
require_env_file
require_compose_base
require_docker_daemon

container="$(forge_compose ps -q --status running claude-api 2>/dev/null | head -n 1)"
[ -n "$container" ] || die "claude-api is not running. Start the stack first: just up"

# A container created before the login mount existed would lose the login on its next restart.
if ! docker inspect --format '{{range .Mounts}}{{.Destination}} {{end}}' "$container" | grep -q '/home/agent/\.claude'; then
  die "claude-api has no login mount (/home/agent/.claude): it was created before that mount existed. Recreate it with: just up"
fi

api_view() { # what the agents API reports, from inside the container (no secret involved)
  docker exec "$container" node -e "fetch('http://127.0.0.1:8090/healthz').then(r=>r.json()).then(j=>console.log('agents API healthz: llm_configured='+j.llm_configured)).catch(()=>{console.log('agents API healthz: unreachable');process.exit(1)})"
}

case "$action" in
  login)
    [ -t 0 ] && [ -t 1 ] || die "the OAuth login is interactive and needs a terminal. Run it from your own shell (inside Claude Code: ! just login)"
    log "Signing the agents in. Open the URL that is printed, sign in with the account the agents should use, and paste the code back here."
    log "Use an account whose terms allow automated, headless use. The credential is readable by the agent process (config/agents/README.md)."
    docker exec -it "$container" claude auth login
    docker exec "$container" claude auth status || true
    api_view
    ;;
  status)
    docker exec "$container" claude auth status || true
    api_view
    ;;
  logout)
    docker exec "$container" claude auth logout
    api_view || true
    ;;
esac
