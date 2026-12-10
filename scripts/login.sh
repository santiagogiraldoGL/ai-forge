#!/usr/bin/env bash
# just login: sign the claude-api agent container in with an OAuth account instead of an API key.
#
#   just login           interactive `claude auth login`: open the printed URL, paste the code back
#   just login status    the container's sign-in state, and what the agents API reports (llm_configured)
#   just login logout    sign out (removes the stored credential)
#
# The login is stored in .runtime/agents/claude-auth (bind-mounted at /home/agent/.claude), so it
# survives restarts. The host's own Claude profile is never mounted. See config/agents/README.md.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() { sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

[ "$#" -le 1 ] || { usage >&2; die "usage: just login [status|logout]"; }
action="${1:-login}"
case "$action" in
  login|status|logout) ;;
  *) usage >&2; die "unknown action '${action}'. usage: just login [status|logout]" ;;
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
