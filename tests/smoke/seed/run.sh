#!/usr/bin/env bash
# Smoke test for the seeded state (scripts/seed.sh). Needs the full stack up and seeded.
# Never false-passes: every check runs in its own subshell and fails on any error, an empty
# result is a failure, and the script fails if fewer than the expected number of checks ran.
# All probes run inside containers (docker exec); nothing is sent from the host to the network.
# Secret values are used only through the seed helpers (stdin/curl config) and never printed.
# The fixed exercise logins (username = password, LLDAP admin adminadmin; see scripts/seed/lib.sh) are
# verified with real authentication against LLDAP, Gitea and Grafana, not just by reading files.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${here}/../../.." && pwd)"
# shellcheck source=../../../scripts/seed/lib.sh
. "${repo_root}/scripts/seed/lib.sh"
. "${repo_root}/scripts/seed/identity.sh"
. "${repo_root}/scripts/seed/gitea.sh"
. "${repo_root}/scripts/seed/grafana.sh"
. "${repo_root}/scripts/seed/knowledge.sh"

expected_checks=44
ran=0
failures=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }
check() { # description function [args...]; the function runs in a subshell, any non-zero exit fails
  local description="$1"; shift
  ran=$((ran + 1))
  if ( set -e; "$@" ) >/dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

command -v docker >/dev/null 2>&1 || { echo "FAIL  docker not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "FAIL  docker daemon not reachable" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL  jq not installed" >&2; exit 1; }
[ -f "$FORGE_ENV_FILE" ] || { echo "FAIL  missing .env" >&2; exit 1; }
seed_export_env

LLDAP_CID="$(seed_container lldap)"
GITEA_CID="$(seed_container gitea)"
[ -n "$LLDAP_CID" ] || { echo "FAIL  lldap is not running" >&2; exit 1; }
[ -n "$GITEA_CID" ] || { echo "FAIL  gitea is not running" >&2; exit 1; }
IDENTITY_SECRETS_DIR="${FORGE_RUNTIME_DIR}/secrets/identity"

# --- helpers used by the checks -------------------------------------------------------------
service_healthy() { # service
  local cid state
  cid="$(seed_container "$1")"; [ -n "$cid" ]
  state="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")"
  [ "$state" = "healthy" ]
}
ldap_login_works() { # user password_file
  [ -s "$2" ]; lldap_login "$1" < "$2" | grep -q .
}
ldap_fixed_login_works() { # user password : authenticates against LLDAP with the literal password
  printf '%s' "$2" | lldap_login "$1" | grep -q .
}
gitea_basic_login_works() { # user password : Gitea API basic auth, password handed over a pipe
  gitea_basic "$1" <(printf '%s' "$2") GET /user
  [ "$GITEA_STATUS" = "200" ]
  [ "$(printf '%s' "$GITEA_BODY" | jq -r .login)" = "$1" ]
}
grafana_fixed_login_works() { # no reset: a failing login must fail the test
  GRAFANA_CID="$(seed_container grafana)"; [ -n "$GRAFANA_CID" ]
  GRAFANA_ADMIN_PASSWORD="$GRAFANA_FIXED_ADMIN_PASSWORD" GRAFANA_ADMIN_USER=admin grafana_get /api/user | jq -e '.login == "admin" and .isGrafanaAdmin == true'
}
obsidian_without_own_login() { # no login env on the container, and its web port gives no Basic auth challenge
  local cid status
  cid="$(seed_container obsidian)"; [ -n "$cid" ]
  ! obsidian_has_gui_login "$cid"
  status="$(docker exec "$cid" curl -s -o /dev/null -w '%{http_code}' -m 15 http://127.0.0.1:3000/)"
  [ "$status" = "200" ]
}
summary_lists_fixed_logins() {
  local file="${FORGE_RUNTIME_DIR}/seed-summary.txt"
  grep -q "^LLDAP admin .* admin / ${LLDAP_ADMIN_FIXED_PASSWORD}\$" "$file"
  grep -q "^Gitea site admin .* admin / ${LLDAP_ADMIN_FIXED_PASSWORD}\$" "$file"
  grep -q "^Developer .* developer / ${DEVELOPER_LOGIN_PASSWORD}\$" "$file"
  grep -q "^Gitea bot user .* forge-worker / ${FORGE_WORKER_LOGIN_PASSWORD}\$" "$file"
  grep -q "^Grafana admin .* admin / ${GRAFANA_FIXED_ADMIN_PASSWORD}\$" "$file"
  ! grep -q "^Obsidian GUI" "$file"
}
in_group() { # user group
  LLDAP_TOKEN="$(lldap_login admin < "${IDENTITY_SECRETS_DIR}/lldap_admin_password")"
  lldap_graphql 'query($id: String!) { user(userId: $id) { groups { displayName } } }' \
    "$(jq -nc --arg id "$1" '{id: $id}')" | jq -e --arg g "$2" '.data.user.groups | map(.displayName) | index($g) != null'
}
# Request through Traefik with a Host header, from inside the gitea container (edge network).
traefik_status() { # host path expected_status [location_substring]
  local out
  out="$(docker exec "$GITEA_CID" curl -ks -o /dev/null -D - -m 15 -H "Host: $1" "https://traefik:8443$2")"
  printf '%s' "$out" | head -n 1 | grep -q " $3"
  if [ -n "${4:-}" ]; then printf '%s' "$out" | grep -i '^location:' | grep -q "$4"; fi
}
agents_health() {
  docker exec "$GITEA_CID" curl -ks -m 15 -H "Host: agents.forge.localhost" "https://traefik:8443/healthz" | jq -e '.status == "ok"'
}
token_user() { # token_file -> login
  gitea_token "$1" GET /user
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -r '.login + " " + (.is_admin | tostring)'
}
admin_token_is_admin()  { [ "$(token_user "$(seed_secret_path gitea_admin_token)")" = "admin true" ]; }
worker_token_is_bot()   { [ "$(token_user "${FORGE_RUNTIME_DIR}/secrets/agents/gitea_worker_token")" = "forge-worker false" ]; }
mcp_token_matches_env() { [ -s "$(seed_secret_path gitea_mcp_token)" ] && [ "$(env_value GITEA_MCP_ACCESS_TOKEN)" = "$(cat "$(seed_secret_path gitea_mcp_token)")" ] && [ "$(token_user "$(seed_secret_path gitea_mcp_token)")" = "forge-worker false" ]; }
mcp_token_is_read_only() { # a write with the read-only token must be refused
  gitea_token "$(seed_secret_path gitea_mcp_token)" POST "/repos/forge/hello-forge/issues" '{"title":"must fail"}'
  [ "$GITEA_STATUS" = "403" ] || [ "$GITEA_STATUS" = "401" ]
}
org_and_repo_exist() {
  gitea_token "$(seed_secret_path gitea_admin_token)" GET /repos/forge/hello-forge/contents/README.md
  [ "$GITEA_STATUS" = "200" ]
}
admin_is_org_owner() {
  gitea_token "$(seed_secret_path gitea_admin_token)" GET /orgs/forge/members/admin
  [ "$GITEA_STATUS" = "204" ]
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "/orgs/forge/teams"
  owners_id="$(printf '%s' "$GITEA_BODY" | jq -r '.[] | select(.name == "Owners") | .id')"
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "/teams/${owners_id}/members/admin"
  [ "$GITEA_STATUS" = "200" ]
}
legacy_ldap_user_absent() {
  LLDAP_TOKEN="$(lldap_login admin < "${IDENTITY_SECRETS_DIR}/lldap_admin_password")"
  ! lldap_user_exists forge-admin
}
legacy_gitea_user_absent() { ! gitea_user_listed forge-admin; }
worker_can_read_repo() {
  gitea_token "${FORGE_RUNTIME_DIR}/secrets/agents/gitea_worker_token" GET /repos/forge/hello-forge
  [ "$GITEA_STATUS" = "200" ]
}
runner_idle() {
  gitea_token "$(seed_secret_path gitea_admin_token)" GET /admin/actions/runners
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -e '.runners | length > 0 and (.[0].status == "online" or .[0].status == "idle") and (.[0].busy == false)'
}
dockhand_environment() {
  DOCKHAND_CID="$(seed_container dockhand)"; [ -n "$DOCKHAND_CID" ]
  docker exec "$DOCKHAND_CID" curl -fsS -m 20 http://127.0.0.1:3000/api/environments | jq -e 'map(select(.name == "ai-forge" and .host == "docker-socket-proxy")) | length == 1'
}
CMS_REPO_API="/repos/forge/cms-example"
cms_file() { # path -> decoded file content from main
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "${CMS_REPO_API}/contents/$1?ref=main"
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -r .content | base64 -d
}
cms_repo_has_site_files() {
  cms_file hugo.toml | grep -q .
  cms_file .forge/agents.yaml | grep -q '@forge-worker'
  cms_file deploy/compose.yaml | grep -q 'cms-site'
}
cms_repo_has_ci_workflow() { # host-mode runner label, no JavaScript actions
  local workflow; workflow="$(cms_file .gitea/workflows/ci.yaml)"
  printf '%s' "$workflow" | grep -q 'runs-on: forge-host'
  ! printf '%s' "$workflow" | grep -Eq '^\s*-?\s*uses:'
  cms_file scripts/install-hugo.sh | grep -q 'sha256sum -c'
}
cms_decap_config_rendered() { # no template placeholder left, and a real OAuth client id is present
  local config; config="$(cms_file static/admin/config.yml)"
  ! printf '%s' "$config" | grep -q '__[A-Z_]*__'
  printf '%s' "$config" | grep -Eq 'app_id: [0-9a-f-]{36}'
}
cms_labels_exist() {
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "${CMS_REPO_API}/labels?limit=100"
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -e '[.[].name] as $names | all(["agent-ready","type/feature","type/bug","type/content","type/chore","priority/high","priority/medium","priority/low","status/ready","status/in-progress","status/review"][]; . as $wanted | $names | index($wanted) != null)'
}
cms_milestones_exist() {
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "${CMS_REPO_API}/milestones?state=all"
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -e 'length >= 2'
}
cms_backlog_seeded() {
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "${CMS_REPO_API}/issues?state=open&type=issues&limit=50"
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -e 'length >= 10'
}
cms_agent_issue_mentions_worker() { # an agent-ready issue, assigned to forge-worker, that mentions it
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "${CMS_REPO_API}/issues?state=open&type=issues&labels=agent-ready&limit=50"
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -e 'map(select((.body | contains("@forge-worker")) and ([.assignees[]?.login] | index("forge-worker") != null))) | length >= 3'
}
cms_mention_webhook_inactive() { # wired for the future dispatcher, switched off until it exists
  gitea_token "$(seed_secret_path gitea_admin_token)" GET "${CMS_REPO_API}/hooks"
  [ "$GITEA_STATUS" = "200" ]
  printf '%s' "$GITEA_BODY" | jq -e 'map(select(.config.url == "http://forge-dispatcher:8080/hooks/gitea" and .active == false and (.events | index("issue_comment") != null))) | length == 1'
}
grafana_ready() { seed_grafana; }
summary_file_private() {
  local file="${FORGE_RUNTIME_DIR}/seed-summary.txt"
  [ -s "$file" ]
  [ "$(stat -f '%Lp' "$file" 2>/dev/null || stat -c '%a' "$file")" = "600" ]
  ! grep -q "not created yet" "$file"
}
agents_have_worker_token() {
  [ -s "${FORGE_RUNTIME_DIR}/secrets/agents/gitea_worker_token" ]
  docker exec "$(seed_container claude-api)" sh -c 'test -s /run/secrets/gitea_worker_token'
}

# --- checks ---------------------------------------------------------------------------------
check "authelia container healthy (startup check passes)" service_healthy authelia
check "lldap container healthy" service_healthy lldap
check "traefik container healthy" service_healthy traefik
check "LDAP admin logs in with admin / adminadmin" ldap_fixed_login_works admin "$LLDAP_ADMIN_FIXED_PASSWORD"
check "lldap_admin_password secret file equals the account password" ldap_login_works admin "${IDENTITY_SECRETS_DIR}/lldap_admin_password"
check "LDAP bind user authelia can log in" ldap_login_works authelia "${IDENTITY_SECRETS_DIR}/authelia_ldap_bind_password"
check "LDAP developer logs in with developer / developer" ldap_fixed_login_works developer "$DEVELOPER_LOGIN_PASSWORD"
check "authelia is in lldap_strict_readonly" in_group authelia lldap_strict_readonly
check "admin is in forge-admins (full Authelia access)" in_group admin forge-admins
check "developer is in forge-users" in_group developer forge-users
check "auth.forge.localhost serves the Authelia portal (200)" traefik_status auth.forge.localhost /api/health 200
check "git.forge.localhost routed to Gitea (200)" traefik_status git.forge.localhost /api/healthz 200
check "grafana.forge.localhost routed (302 to its login)" traefik_status grafana.forge.localhost / 302
check "logs.forge.localhost requires Authelia (302)" traefik_status logs.forge.localhost / 302 auth.forge.localhost
check "dockhand.forge.localhost requires Authelia (302)" traefik_status dockhand.forge.localhost / 302 auth.forge.localhost
check "agents.forge.localhost /healthz reaches claude-api" agents_health
check "gitea admin token works and is admin" admin_token_is_admin
check "gitea worker token works and is a non-admin bot" worker_token_is_bot
check "gitea MCP token equals .env value and is the read-only worker" mcp_token_matches_env
check "gitea MCP token cannot write (read-only scopes)" mcp_token_is_read_only
check "org forge and repo forge/hello-forge with README exist" org_and_repo_exist
check "admin is an owner of org forge" admin_is_org_owner
check "legacy LDAP user forge-admin is gone" legacy_ldap_user_absent
check "legacy gitea user forge-admin is gone" legacy_gitea_user_absent
check "worker can read forge/hello-forge via team membership" worker_can_read_repo
check "gitea runner registered, online and idle" runner_idle
check "dockhand has the ai-forge environment on the socket proxy" dockhand_environment
check "gitea admin basic auth works (admin / adminadmin)" gitea_basic_login_works admin "$LLDAP_ADMIN_FIXED_PASSWORD"
check "gitea forge-worker basic auth works (forge-worker / forge-worker)" gitea_basic_login_works forge-worker "$FORGE_WORKER_LOGIN_PASSWORD"
check "grafana admin / admin authenticates against the API" grafana_fixed_login_works
check "obsidian container has no login of its own (web port answers 200, no Basic challenge)" obsidian_without_own_login
check "vault.forge.localhost requires Authelia (302)" traefik_status vault.forge.localhost / 302 auth.forge.localhost
check "grafana admin login, Loki datasource and dashboards healthy" grafana_ready
check "agents containers mounted a non-empty worker token" agents_have_worker_token
check "seed-summary.txt is mode 600 and complete" summary_file_private
check "seed-summary.txt lists the fixed username / password pairs" summary_lists_fixed_logins
check "forge/cms-example has the Hugo site, agent config and deploy stack" cms_repo_has_site_files
check "forge/cms-example has the CI workflow on the forge-host runner with a verified Hugo install" cms_repo_has_ci_workflow
check "forge/cms-example Decap config is rendered with a real OAuth client id" cms_decap_config_rendered
check "forge/cms-example has the type, priority, status and agent-ready labels" cms_labels_exist
check "forge/cms-example has two milestones" cms_milestones_exist
check "forge/cms-example backlog has at least 10 open issues" cms_backlog_seeded
check "forge/cms-example has agent-ready issues assigned to and mentioning forge-worker" cms_agent_issue_mentions_worker
check "forge/cms-example mention webhook targets the dispatcher and is inactive" cms_mention_webhook_inactive

if [ "$ran" -lt "$expected_checks" ]; then
  echo "FAIL  only ${ran} checks ran, expected at least ${expected_checks}" >&2
  exit 1
fi
if (( failures > 0 )); then echo "${failures} of ${ran} check(s) failed" >&2; exit 1; fi
echo "seed smoke: all ${ran} checks passed"
