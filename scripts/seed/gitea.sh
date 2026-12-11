#!/usr/bin/env bash
# Gitea seed (phase 3): admin user, bot user, scoped tokens, org, team, sample repository and the
# Actions runner. Needs the stack up (gitea healthy). Idempotent: users/tokens are only created
# when they do not work yet, and existing org/team/repo are left alone.
# All API calls run through `docker exec gitea curl` against 127.0.0.1:3000; credentials are
# handed to curl on stdin (curl -K -), so they never appear in a process argument list.
#
# Users: admin (site admin and owner of org forge; fixed password adminadmin, same as the LLDAP admin)
# and forge-worker (bot; fixed password forge-worker). The former forge-admin user is deleted when it
# is present and owns no personal repository. Tokens are random.
# Tokens (files under .runtime/secrets/):
#   seed/gitea_admin_token         admin, scope all (operator use)
#   agents/gitea_worker_token      forge-worker, repo + issue write (read by claude-api/opencode-api)
#   seed/gitea_mcp_token           forge-worker, read-only scopes; also written to .env GITEA_MCP_ACCESS_TOKEN
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GITEA_CID=""
GITEA_STATUS=""
GITEA_BODY=""
GITEA_ORG="forge"
GITEA_SAMPLE_REPO="hello-forge"
GITEA_ADMIN_USER="admin"
GITEA_LEGACY_ADMIN_USER="forge-admin"
GITEA_WORKER_USER="forge-worker"
AGENTS_SECRETS_DIR="${FORGE_RUNTIME_DIR}/secrets/agents"

# Sets GITEA_STATUS and GITEA_BODY. AUTH is a curl config line holding the credential.
gitea_curl() { # auth_config_line method path [json_body]
  local auth="$1" method="$2" path="$3" body="${4:-}" config out
  config="$(printf '%s\nrequest = "%s"\nurl = "http://127.0.0.1:3000/api/v1%s"\nheader = "Content-Type: application/json"\nwrite-out = "\\n%%{http_code}"' \
    "$auth" "$method" "$path")"
  if [ -n "$body" ]; then config="${config}"$'\n'"data = $(printf '%s' "$body" | jq -Rs .)"; fi
  out="$(printf '%s\n' "$config" | docker exec -i "$GITEA_CID" curl -sS -K - 2>/dev/null)" || out=$'\n000'
  GITEA_STATUS="${out##*$'\n'}"
  GITEA_BODY="${out%$'\n'*}"
}

gitea_basic()  { # user password_file method path [body]
  local user="$1" password_file="$2"; shift 2
  gitea_curl "user = \"${user}:$(cat "$password_file")\"" "$@"
}
gitea_token()  { # token_file method path [body]
  local token_file="$1"; shift
  gitea_curl "header = \"Authorization: token $(cat "$token_file")\"" "$@"
}

gitea_user_listed() { docker exec "$GITEA_CID" gitea admin user list 2>/dev/null | awk 'NR > 1 {print $2}' | grep -qx "$1"; }

gitea_ensure_user() { # user email password_file admin(true|false)
  local user="$1" email="$2" password_file="$3" admin_flag=""
  [ "$4" = "true" ] && admin_flag="--admin"
  gitea_basic "$user" "$password_file" GET /user
  if [ "$GITEA_STATUS" = "200" ]; then seed_ok "gitea user ${user}"; return 0; fi
  if gitea_user_listed "$user"; then
    docker exec -i "$GITEA_CID" sh -c 'read -r pw; exec gitea admin user change-password --username "$1" --password "$pw" --must-change-password=false >/dev/null' _ "$user" < "$password_file" \
      || die "could not reset the password of gitea user ${user}"
    seed_made "gitea password for ${user} (reset)"
  else
    # shellcheck disable=SC2086  # admin_flag is intentionally empty or one word
    docker exec -i "$GITEA_CID" sh -c 'read -r pw; exec gitea admin user create --username "$1" --email "$2" --password "$pw" --must-change-password=false $3 >/dev/null' _ "$user" "$email" "$admin_flag" < "$password_file" \
      || die "could not create gitea user ${user}"
    seed_made "gitea user ${user}"
  fi
  gitea_basic "$user" "$password_file" GET /user
  [ "$GITEA_STATUS" = "200" ] || die "gitea login as ${user} fails after creation (HTTP ${GITEA_STATUS})"
}

# Creates a token file only when the existing one is missing or rejected by Gitea. By default the
# token is checked with GET /user (and must belong to `user`). A token without the read:user scope
# cannot call that, so pass check_path (an API path the token's scopes can read) and a 200 is enough;
# otherwise every run would revoke and re-issue it and anything holding the old value goes stale.
gitea_ensure_token() { # user password_file token_name scopes out_file mode [check_path]
  local user="$1" password_file="$2" name="$3" scopes="$4" out_file="$5" mode="$6" check_path="${7:-}" token
  if [ -s "$out_file" ]; then
    if [ -n "$check_path" ]; then
      gitea_token "$out_file" GET "$check_path"
      if [ "$GITEA_STATUS" = "200" ]; then seed_ok "token ${name} (${user})"; return 1; fi
    else
      gitea_token "$out_file" GET /user
      if [ "$GITEA_STATUS" = "200" ] && [ "$(printf '%s' "$GITEA_BODY" | jq -r .login)" = "$user" ]; then seed_ok "token ${name} (${user})"; return 1; fi
    fi
  fi
  gitea_basic "$user" "$password_file" DELETE "/users/${user}/tokens/${name}"
  token="$(docker exec "$GITEA_CID" gitea admin user generate-access-token --username "$user" --token-name "$name" --scopes "$scopes" --raw 2>/dev/null | tr -d '\r\n')"
  [ -n "$token" ] || die "gitea did not return a token for ${user}/${name}"
  mkdir -p "$(dirname "$out_file")"
  ( umask 077; printf '%s' "$token" > "$out_file" )
  chmod "$mode" "$out_file"
  token=""
  seed_made "token ${name} (${user}) -> ${out_file#"$FORGE_ROOT"/}"
  return 0
}

gitea_ensure_org_and_team() {
  local admin_token team_id
  admin_token="$(seed_secret_path gitea_admin_token)"
  gitea_token "$admin_token" GET "/orgs/${GITEA_ORG}"
  if [ "$GITEA_STATUS" = "200" ]; then seed_ok "org ${GITEA_ORG}"; else
    gitea_token "$admin_token" POST /orgs "$(jq -nc --arg name "$GITEA_ORG" '{username: $name, full_name: "Forge", visibility: "private"}')"
    [ "$GITEA_STATUS" = "201" ] || die "creating org ${GITEA_ORG} failed (HTTP ${GITEA_STATUS})"
    seed_made "org ${GITEA_ORG}"
  fi
  gitea_token "$admin_token" GET "/orgs/${GITEA_ORG}/teams"
  team_id="$(printf '%s' "$GITEA_BODY" | jq -r '.[] | select(.name == "workers") | .id' 2>/dev/null || true)"
  if [ -n "$team_id" ]; then seed_ok "team workers"; else
    gitea_token "$admin_token" POST "/orgs/${GITEA_ORG}/teams" \
      '{"name":"workers","description":"Bot users that push work/* branches and open pull requests","permission":"write","includes_all_repositories":true,"can_create_org_repo":false,"units":["repo.code","repo.issues","repo.pulls"]}'
    [ "$GITEA_STATUS" = "201" ] || die "creating team workers failed (HTTP ${GITEA_STATUS})"
    team_id="$(printf '%s' "$GITEA_BODY" | jq -r '.id')"
    seed_made "team workers"
  fi
  gitea_token "$admin_token" PUT "/teams/${team_id}/members/${GITEA_WORKER_USER}"
  case "$GITEA_STATUS" in 204) seed_ok "${GITEA_WORKER_USER} is a member of team workers" ;; *) die "adding ${GITEA_WORKER_USER} to team workers failed (HTTP ${GITEA_STATUS})" ;; esac
  gitea_ensure_org_owner "$GITEA_ADMIN_USER"
}

# Makes USER a member of the org's Owners team (idempotent; needs a site-admin token).
gitea_ensure_org_owner() { # user
  local admin_token owners_id
  admin_token="$(seed_secret_path gitea_admin_token)"
  gitea_token "$admin_token" GET "/orgs/${GITEA_ORG}/teams"
  owners_id="$(printf '%s' "$GITEA_BODY" | jq -r '.[] | select(.name == "Owners") | .id' 2>/dev/null || true)"
  [ -n "$owners_id" ] || die "org ${GITEA_ORG} has no Owners team"
  gitea_token "$admin_token" GET "/teams/${owners_id}/members/${1}"
  if [ "$GITEA_STATUS" = "200" ]; then seed_ok "${1} is an owner of org ${GITEA_ORG}"; return 0; fi
  gitea_token "$admin_token" PUT "/teams/${owners_id}/members/${1}"
  [ "$GITEA_STATUS" = "204" ] || die "adding ${1} to the Owners team of ${GITEA_ORG} failed (HTTP ${GITEA_STATUS})"
  seed_made "${1} is now an owner of org ${GITEA_ORG}"
}

# Deletes the Gitea user that earlier seeds created as site admin. Refuses (dies) when it still owns
# personal repositories, so no data is lost. Call only after the replacement admin is verified.
gitea_ensure_legacy_admin_removed() {
  local admin_token repo_count
  admin_token="$(seed_secret_path gitea_admin_token)"
  gitea_user_listed "$GITEA_LEGACY_ADMIN_USER" || { seed_ok "gitea user ${GITEA_LEGACY_ADMIN_USER} absent"; return 0; }
  gitea_token "$admin_token" GET "/users/${GITEA_LEGACY_ADMIN_USER}/repos?limit=1"
  [ "$GITEA_STATUS" = "200" ] || die "could not list repositories of ${GITEA_LEGACY_ADMIN_USER} (HTTP ${GITEA_STATUS})"
  repo_count="$(printf '%s' "$GITEA_BODY" | jq 'length')"
  [ "$repo_count" = "0" ] || die "gitea user ${GITEA_LEGACY_ADMIN_USER} owns personal repositories; move or delete them, then re-run"
  # Gitea refuses to delete a user that still belongs to an organization, so remove the org
  # membership first (the new admin is already an owner of the org, so it is never ownerless).
  gitea_token "$admin_token" DELETE "/orgs/${GITEA_ORG}/members/${GITEA_LEGACY_ADMIN_USER}"
  case "$GITEA_STATUS" in
    204|404) ;;
    *) die "could not remove ${GITEA_LEGACY_ADMIN_USER} from org ${GITEA_ORG} (HTTP ${GITEA_STATUS})" ;;
  esac
  docker exec "$GITEA_CID" gitea admin user delete --username "$GITEA_LEGACY_ADMIN_USER" >/dev/null 2>&1 \
    || die "could not delete gitea user ${GITEA_LEGACY_ADMIN_USER}"
  seed_made "gitea user ${GITEA_LEGACY_ADMIN_USER} removed"
}

gitea_put_file() { # path message content
  local admin_token; admin_token="$(seed_secret_path gitea_admin_token)"
  gitea_token "$admin_token" POST "/repos/${GITEA_ORG}/${GITEA_SAMPLE_REPO}/contents/$1" \
    "$(jq -nc --arg message "$2" --arg content "$(printf '%s\n' "$3" | base64 | tr -d '\n')" '{message: $message, content: $content, branch: "main"}')"
  [ "$GITEA_STATUS" = "201" ] || die "creating $1 in ${GITEA_ORG}/${GITEA_SAMPLE_REPO} failed (HTTP ${GITEA_STATUS})"
}

gitea_ensure_sample_repo() {
  local admin_token; admin_token="$(seed_secret_path gitea_admin_token)"
  gitea_token "$admin_token" GET "/repos/${GITEA_ORG}/${GITEA_SAMPLE_REPO}"
  if [ "$GITEA_STATUS" = "200" ]; then seed_ok "repo ${GITEA_ORG}/${GITEA_SAMPLE_REPO}"; return 0; fi
  gitea_token "$admin_token" POST "/orgs/${GITEA_ORG}/repos" \
    "$(jq -nc --arg name "$GITEA_SAMPLE_REPO" '{name: $name, description: "Sample repository seeded by scripts/seed.sh", private: true, default_branch: "main"}')"
  [ "$GITEA_STATUS" = "201" ] || die "creating repo ${GITEA_ORG}/${GITEA_SAMPLE_REPO} failed (HTTP ${GITEA_STATUS})"
  gitea_put_file README.md "Add README" "# hello-forge

Sample repository seeded by \`scripts/seed.sh\`. Clone it over HTTPS through Traefik, push a
branch, open a pull request, and mention an agent to try the factory."
  gitea_put_file .gitea/workflows/hello.yaml "Add hello workflow for the host runner" "name: hello
on: [push, workflow_dispatch]
jobs:
  hello:
    runs-on: forge-host
    steps:
      - run: echo \"hello from the forge runner\""
  seed_made "repo ${GITEA_ORG}/${GITEA_SAMPLE_REPO} (README.md, .gitea/workflows/hello.yaml)"
}

# Starts the runner through the module script, then waits until Gitea reports it idle.
gitea_ensure_runner() {
  local admin_token waited=0 status=""
  admin_token="$(seed_secret_path gitea_admin_token)"
  [ -n "${FORGE_DATA_DIR:-}" ] || die "FORGE_DATA_DIR is not set (.env)"
  bash "${FORGE_ROOT}/config/gitea/scripts/register-runner.sh" | sed 's/^/   runner  /' || die "runner registration failed"
  while [ "$waited" -lt 90 ]; do
    gitea_token "$admin_token" GET /admin/actions/runners
    # Gitea reports a connected runner as "online" (older versions: "idle"); busy=false means idle.
    status="$(printf '%s' "$GITEA_BODY" | jq -r '.runners[0] | if .busy == false then .status else "busy" end // empty' 2>/dev/null || true)"
    if [ "$status" = "online" ] || [ "$status" = "idle" ]; then seed_ok "runner connected and idle (status: ${status})"; return 0; fi
    sleep 3; waited=$((waited + 3))
  done
  die "runner is not online/idle in Gitea after 90s (last status: '${status:-none}'); check: docker compose logs runner"
}

seed_gitea() {
  local worker_changed=0 mcp_changed=0
  require_seed_tools
  seed_export_env
  seed_step "Gitea"
  seed_wait_healthy gitea 180
  GITEA_CID="$(seed_container gitea)"
  [ -n "$GITEA_CID" ] || die "gitea is not running"

  seed_set_fixed_password gitea_admin_password "$LLDAP_ADMIN_FIXED_PASSWORD"
  seed_set_fixed_password forge_worker_password "$FORGE_WORKER_LOGIN_PASSWORD"
  gitea_ensure_user "$GITEA_ADMIN_USER" admin@forge.localhost "$(seed_secret_path gitea_admin_password)" true
  gitea_ensure_user "$GITEA_WORKER_USER" forge-worker@forge.localhost "$(seed_secret_path forge_worker_password)" false

  gitea_ensure_token "$GITEA_ADMIN_USER" "$(seed_secret_path gitea_admin_password)" admin-seed all \
    "$(seed_secret_path gitea_admin_token)" 600 || true
  gitea_ensure_token "$GITEA_WORKER_USER" "$(seed_secret_path forge_worker_password)" forge-worker-seed \
    "write:repository,write:issue,read:organization,read:user" "${AGENTS_SECRETS_DIR}/gitea_worker_token" 644 && worker_changed=1
  gitea_ensure_token "$GITEA_WORKER_USER" "$(seed_secret_path forge_worker_password)" forge-mcp-seed \
    "read:repository,read:issue,read:organization,read:user" "$(seed_secret_path gitea_mcp_token)" 600 && mcp_changed=1

  if [ "$mcp_changed" = 1 ] || [ "$(env_value GITEA_MCP_ACCESS_TOKEN)" != "$(cat "$(seed_secret_path gitea_mcp_token)")" ]; then
    seed_set_env GITEA_MCP_ACCESS_TOKEN "$(cat "$(seed_secret_path gitea_mcp_token)")"
    forge_compose up -d --force-recreate --no-deps gitea-mcp >/dev/null 2>&1 || die "could not recreate gitea-mcp"
    seed_made "gitea-mcp recreated with the new token"
  else seed_ok "gitea-mcp token in .env"; fi
  if [ "$worker_changed" = 1 ]; then
    # The agent entrypoints read the secret once at start.
    forge_compose restart claude-api opencode-api >/dev/null 2>&1 || warn "could not restart the agent containers; restart them to pick up the worker token"
    seed_made "agent containers restarted to load the worker token"
  fi

  gitea_ensure_org_and_team
  gitea_ensure_sample_repo
  seed_step "Actions runner"
  gitea_ensure_runner
  seed_step "Legacy forge-admin cleanup"
  gitea_ensure_legacy_admin_removed
  rm -f "$(seed_secret_path forge_admin_password)"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_gitea
fi
