#!/usr/bin/env bash
# CMS example seed (phase 3): the repository forge/cms-example (Hugo + Decap CMS), its labels,
# milestones and backlog, and the @forge-worker mention webhook. Needs the stack up and seed_gitea
# done (admin token, org forge, team workers). Idempotent: every object is only created when it is
# absent, so edits made in Gitea are never overwritten.
#
# Content comes from seed/templates/cms-example/ (pushed as ONE commit) and the backlog from
# seed/templates/cms-example.backlog.json. Two placeholders in the template are rendered here:
#   __FORGE_HTTPS_PORT__         the stack's HTTPS port
#   __DECAP_OAUTH_CLIENT_ID__    client id of the Gitea OAuth2 application "decap-cms-example"
#
# Mentions: the repo carries .forge/agents.yaml (the contract), the `agent-ready` label and issues
# assigned to forge-worker that mention it. The webhook to the future dispatcher is created
# INACTIVE (nothing listens at forge-dispatcher yet); activate it when the dispatcher exists.
# Gitea has no REST API for project boards, so labels status/* stand in for board columns.
# shellcheck source=gitea.sh
. "$(dirname "${BASH_SOURCE[0]}")/gitea.sh"
# shellcheck source=dockhand.sh
. "$(dirname "${BASH_SOURCE[0]}")/dockhand.sh"

CMS_REPO="cms-example"
CMS_REPO_API="/repos/${GITEA_ORG}/${CMS_REPO}"
CMS_TEMPLATE_DIR="${FORGE_ROOT}/seed/templates/cms-example"
CMS_BACKLOG_FILE="${FORGE_ROOT}/seed/templates/cms-example.backlog.json"
CMS_SECRETS_DIR="${FORGE_RUNTIME_DIR}/secrets/cms"
CMS_OAUTH_APP_NAME="decap-cms-example"
CMS_OAUTH_CLIENT_ID=""
CMS_DISPATCHER_URL="http://forge-dispatcher:8080/hooks/gitea"
CMS_LABELS_JSON="[]"
CMS_MILESTONES_JSON="[]"
# name:color. Labels with a "/" are scoped (exclusive): an issue holds one status, one priority.
CMS_LABELS=(
  "type/feature:#1d76db" "type/bug:#d73a4a" "type/content:#0e8a16" "type/chore:#cfd3d7"
  "priority/high:#b60205" "priority/medium:#fbca04" "priority/low:#c2e0c6"
  "status/ready:#5319e7" "status/in-progress:#f9d0c4" "status/review:#006b75"
  "agent-ready:#7057ff"
)

cms_admin_token() { seed_secret_path gitea_admin_token; }

# Public PKCE client for Decap. Sets CMS_OAUTH_CLIENT_ID (the id is not a secret).
cms_ensure_oauth_app() {
  local redirect="https://cms.forge.localhost:${FORGE_HTTPS_PORT}/admin/"
  gitea_token "$(cms_admin_token)" GET /user/applications/oauth2
  [ "$GITEA_STATUS" = "200" ] || die "listing Gitea OAuth2 applications failed (HTTP ${GITEA_STATUS})"
  CMS_OAUTH_CLIENT_ID="$(printf '%s' "$GITEA_BODY" | jq -r --arg name "$CMS_OAUTH_APP_NAME" '[.[] | select(.name == $name)][0].client_id // empty')"
  if [ -n "$CMS_OAUTH_CLIENT_ID" ]; then seed_ok "OAuth2 application ${CMS_OAUTH_APP_NAME}"; return 0; fi
  gitea_token "$(cms_admin_token)" POST /user/applications/oauth2 \
    "$(jq -nc --arg name "$CMS_OAUTH_APP_NAME" --arg redirect "$redirect" '{name: $name, redirect_uris: [$redirect], confidential_client: false}')"
  [ "$GITEA_STATUS" = "201" ] || die "creating OAuth2 application ${CMS_OAUTH_APP_NAME} failed (HTTP ${GITEA_STATUS})"
  CMS_OAUTH_CLIENT_ID="$(printf '%s' "$GITEA_BODY" | jq -r '.client_id // empty')"
  [ -n "$CMS_OAUTH_CLIENT_ID" ] || die "Gitea returned no client id for ${CMS_OAUTH_APP_NAME}"
  seed_made "OAuth2 application ${CMS_OAUTH_APP_NAME}"
}

# One "path<TAB>base64" line per template file, placeholders rendered.
cms_template_entries() {
  local file
  while IFS= read -r -d '' file; do
    printf '%s\t' "${file#"${CMS_TEMPLATE_DIR}"/}"
    sed -e "s|__FORGE_HTTPS_PORT__|${FORGE_HTTPS_PORT}|g" -e "s|__DECAP_OAUTH_CLIENT_ID__|${CMS_OAUTH_CLIENT_ID}|g" "$file" | base64 | tr -d '\n'
    printf '\n'
  done < <(find "$CMS_TEMPLATE_DIR" -type f ! -name .DS_Store -print0 | sort -z)
}

cms_ensure_repo() {
  local files message_body
  gitea_token "$(cms_admin_token)" GET "$CMS_REPO_API"
  if [ "$GITEA_STATUS" = "200" ]; then seed_ok "repo ${GITEA_ORG}/${CMS_REPO}"; return 0; fi
  [ -d "$CMS_TEMPLATE_DIR" ] || die "missing template directory ${CMS_TEMPLATE_DIR#"$FORGE_ROOT"/}"
  gitea_token "$(cms_admin_token)" POST "/orgs/${GITEA_ORG}/repos" \
    "$(jq -nc --arg name "$CMS_REPO" '{name: $name, description: "Hugo + Decap CMS example site, seeded by scripts/seed.sh", private: true, default_branch: "main"}')"
  [ "$GITEA_STATUS" = "201" ] || die "creating repo ${GITEA_ORG}/${CMS_REPO} failed (HTTP ${GITEA_STATUS})"
  files="$(cms_template_entries | jq -Rnc '[inputs | split("\t") | {operation: "create", path: .[0], content: .[1]}]')"
  [ "$(printf '%s' "$files" | jq 'length')" -gt 0 ] || die "the CMS template has no files"
  message_body="$(jq -nc --argjson files "$files" '{message: "Seed the CMS example site", branch: "main", files: $files}')"
  gitea_token "$(cms_admin_token)" POST "${CMS_REPO_API}/contents" "$message_body"
  [ "$GITEA_STATUS" = "201" ] || die "pushing the template to ${GITEA_ORG}/${CMS_REPO} failed (HTTP ${GITEA_STATUS})"
  seed_made "repo ${GITEA_ORG}/${CMS_REPO} ($(printf '%s' "$files" | jq 'length') files in one commit)"
}

cms_ensure_labels() {
  local entry name color exclusive existing_labels
  gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/labels?limit=100"
  [ "$GITEA_STATUS" = "200" ] || die "listing labels failed (HTTP ${GITEA_STATUS})"
  existing_labels="$GITEA_BODY"
  for entry in "${CMS_LABELS[@]}"; do
    name="${entry%%:*}"; color="${entry#*:}"
    if printf '%s' "$existing_labels" | jq -e --arg name "$name" 'any(.[]; .name == $name)' >/dev/null; then continue; fi
    exclusive=false; case "$name" in */*) exclusive=true ;; esac
    gitea_token "$(cms_admin_token)" POST "${CMS_REPO_API}/labels" \
      "$(jq -nc --arg name "$name" --arg color "$color" --argjson exclusive "$exclusive" '{name: $name, color: $color, exclusive: $exclusive}')"
    [ "$GITEA_STATUS" = "201" ] || die "creating label ${name} failed (HTTP ${GITEA_STATUS})"
    seed_made "label ${name}"
  done
  gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/labels?limit=100"
  [ "$GITEA_STATUS" = "200" ] || die "listing labels failed (HTTP ${GITEA_STATUS})"
  CMS_LABELS_JSON="$GITEA_BODY"
  seed_ok "labels ($(printf '%s' "$CMS_LABELS_JSON" | jq 'length') in ${GITEA_ORG}/${CMS_REPO})"
}

cms_ensure_milestones() {
  local title description count index
  count="$(jq '.milestones | length' "$CMS_BACKLOG_FILE")"
  for ((index = 0; index < count; index++)); do
    title="$(jq -r ".milestones[${index}].title" "$CMS_BACKLOG_FILE")"
    description="$(jq -r ".milestones[${index}].description" "$CMS_BACKLOG_FILE")"
    gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/milestones?state=all&limit=50"
    [ "$GITEA_STATUS" = "200" ] || die "listing milestones failed (HTTP ${GITEA_STATUS})"
    if printf '%s' "$GITEA_BODY" | jq -e --arg title "$title" 'any(.[]; .title == $title)' >/dev/null; then continue; fi
    gitea_token "$(cms_admin_token)" POST "${CMS_REPO_API}/milestones" \
      "$(jq -nc --arg title "$title" --arg description "$description" '{title: $title, description: $description}')"
    [ "$GITEA_STATUS" = "201" ] || die "creating milestone ${title} failed (HTTP ${GITEA_STATUS})"
    seed_made "milestone ${title}"
  done
  gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/milestones?state=all&limit=50"
  [ "$GITEA_STATUS" = "200" ] || die "listing milestones failed (HTTP ${GITEA_STATUS})"
  CMS_MILESTONES_JSON="$GITEA_BODY"
  seed_ok "milestones ($(printf '%s' "$CMS_MILESTONES_JSON" | jq 'length'))"
}

# Issue payload for backlog entry INDEX: label and milestone names resolved to ids, and agent work
# assigned to forge-worker with a mention line. Fails (empty output) when a name cannot be resolved.
cms_issue_payload() { # issue_json
  jq -nc --argjson issue "$1" --argjson labels "$CMS_LABELS_JSON" --argjson milestones "$CMS_MILESTONES_JSON" '
    ([$issue.labels[] as $name | $labels[] | select(.name == $name) | .id]) as $label_ids
    | ([$milestones[] | select(.title == $issue.milestone) | .id][0]) as $milestone_id
    | select(($label_ids | length) == ($issue.labels | length) and $milestone_id != null)
    | {title: $issue.title,
       body: (if $issue.agent then $issue.body + "\n\n@forge-worker please pick this up" else $issue.body end),
       labels: $label_ids,
       milestone: $milestone_id}
      + (if $issue.agent then {assignees: ["forge-worker"]} else {} end)'
}

cms_ensure_issues() {
  local count index issue title payload existing created=0
  count="$(jq '.issues | length' "$CMS_BACKLOG_FILE")"
  gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/issues?state=all&type=issues&limit=50"
  [ "$GITEA_STATUS" = "200" ] || die "listing issues failed (HTTP ${GITEA_STATUS})"
  existing="$(printf '%s' "$GITEA_BODY" | jq -r '.[].title')"
  for ((index = 0; index < count; index++)); do
    issue="$(jq -c ".issues[${index}]" "$CMS_BACKLOG_FILE")"
    title="$(printf '%s' "$issue" | jq -r .title)"
    if printf '%s\n' "$existing" | grep -Fxq -- "$title"; then continue; fi
    payload="$(cms_issue_payload "$issue")"
    [ -n "$payload" ] || die "backlog issue '${title}' references an unknown label or milestone"
    gitea_token "$(cms_admin_token)" POST "${CMS_REPO_API}/issues" "$payload"
    [ "$GITEA_STATUS" = "201" ] || die "creating issue '${title}' failed (HTTP ${GITEA_STATUS})"
    created=$((created + 1))
  done
  if [ "$created" -gt 0 ]; then seed_made "${created} backlog issues"; else seed_ok "backlog issues (${count})"; fi
}

# Signed webhook for the future dispatcher; inactive until something listens at CMS_DISPATCHER_URL.
cms_ensure_mention_webhook() {
  local secret_file="${CMS_SECRETS_DIR}/dispatcher_webhook_secret"
  gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/hooks"
  [ "$GITEA_STATUS" = "200" ] || die "listing webhooks failed (HTTP ${GITEA_STATUS})"
  if printf '%s' "$GITEA_BODY" | jq -e --arg url "$CMS_DISPATCHER_URL" 'any(.[]; .config.url == $url)' >/dev/null; then
    seed_ok "mention webhook -> ${CMS_DISPATCHER_URL} (inactive until the dispatcher exists)"; return 0
  fi
  if [ ! -s "$secret_file" ]; then
    mkdir -p "$CMS_SECRETS_DIR"; chmod 700 "$CMS_SECRETS_DIR"
    ( umask 077; openssl rand -hex 32 | tr -d '\n' > "$secret_file" )
  fi
  gitea_token "$(cms_admin_token)" POST "${CMS_REPO_API}/hooks" \
    "$(jq -nc --arg url "$CMS_DISPATCHER_URL" --rawfile secret "$secret_file" \
      '{type: "gitea", active: false, events: ["issues", "issue_comment", "pull_request"], config: {url: $url, content_type: "json", secret: $secret}}')"
  [ "$GITEA_STATUS" = "201" ] || die "creating the mention webhook failed (HTTP ${GITEA_STATUS})"
  seed_made "mention webhook -> ${CMS_DISPATCHER_URL} (inactive until the dispatcher exists)"
}

# --- publishing path: Gitea push -> Dockhand git stack -> cms-site container -> Traefik ---------
# Set FORGE_ENABLE_CD=0 (shell or .env) to seed the repo and backlog without any deploy wiring.
cms_deploy_enabled() { [ "${FORGE_ENABLE_CD:-$(env_value FORGE_ENABLE_CD)}" != "0" ]; }

# Writes a random secret file once (mode 600 in a 700 directory).
cms_ensure_secret_file() { # file
  if [ -s "$1" ]; then return 0; fi
  mkdir -p "$CMS_SECRETS_DIR"; chmod 700 "$CMS_SECRETS_DIR"
  ( umask 077; openssl rand -hex 32 | tr -d '\n' > "$1" )
}

# A stack deploy creates and replaces containers, which the read-only socket proxy refuses. This is
# the opt-in documented in config/management/README.md: it is effectively host-level power for
# Dockhand, which is why it is only set here and can be switched off with FORGE_ENABLE_CD=0.
cms_enable_proxy_write_access() {
  local name changed=0
  for name in DOCKHAND_PROXY_POST DOCKHAND_PROXY_DELETE DOCKHAND_PROXY_ALLOW_START DOCKHAND_PROXY_ALLOW_STOP DOCKHAND_PROXY_ALLOW_RESTARTS; do
    if [ "$(env_value "$name")" != "1" ]; then seed_set_env "$name" 1; changed=1; fi
  done
  if [ "$changed" = 1 ]; then
    forge_compose up -d --force-recreate --no-deps docker-socket-proxy >/dev/null 2>&1 || die "could not recreate docker-socket-proxy"
    seed_wait_healthy docker-socket-proxy 60
    seed_made "docker-socket-proxy recreated with write access for stack deploys (FORGE_ENABLE_CD=0 turns this off)"
  else
    seed_ok "docker-socket-proxy write access for stack deploys"
  fi
}

# Read-only bot whose token Dockhand (and the stack's fetch container) uses to clone the repo.
cms_ensure_deployer() {
  local password_file="${CMS_SECRETS_DIR}/forge_deployer_password" team_id
  cms_ensure_secret_file "$password_file"
  gitea_ensure_user forge-deployer forge-deployer@forge.localhost "$password_file" false
  gitea_ensure_token forge-deployer "$password_file" cms-deploy-seed read:repository "${CMS_SECRETS_DIR}/deploy_token" 600 || true
  gitea_token "$(cms_admin_token)" GET "/orgs/${GITEA_ORG}/teams"
  team_id="$(printf '%s' "$GITEA_BODY" | jq -r '.[] | select(.name == "deployers") | .id' 2>/dev/null || true)"
  if [ -z "$team_id" ]; then
    gitea_token "$(cms_admin_token)" POST "/orgs/${GITEA_ORG}/teams" \
      '{"name":"deployers","description":"Read-only bots that deploy sites","permission":"read","includes_all_repositories":false,"can_create_org_repo":false,"units":["repo.code"]}'
    [ "$GITEA_STATUS" = "201" ] || die "creating team deployers failed (HTTP ${GITEA_STATUS})"
    team_id="$(printf '%s' "$GITEA_BODY" | jq -r '.id')"
    seed_made "team deployers (read-only)"
  else
    seed_ok "team deployers"
  fi
  gitea_token "$(cms_admin_token)" PUT "/teams/${team_id}/members/forge-deployer"
  [ "$GITEA_STATUS" = "204" ] || die "adding forge-deployer to team deployers failed (HTTP ${GITEA_STATUS})"
  gitea_token "$(cms_admin_token)" PUT "/teams/${team_id}/repos/${GITEA_ORG}/${CMS_REPO}"
  [ "$GITEA_STATUS" = "204" ] || die "giving team deployers access to ${CMS_REPO} failed (HTTP ${GITEA_STATUS})"
  seed_ok "forge-deployer reads ${GITEA_ORG}/${CMS_REPO} only"
}

# Sets CMS_DOCKHAND_STATUS and CMS_DOCKHAND_BODY. The JSON body travels over stdin so secrets it
# carries never appear in a process argument list.
cms_dockhand() { # method path [json_body]
  local out
  if [ -n "${3:-}" ]; then
    out="$(printf '%s' "$3" | docker exec -i "$DOCKHAND_CID" curl -sS -m 600 -X "$1" -H 'Content-Type: application/json' --data-binary @- -w '\n%{http_code}' "${DOCKHAND_LOCAL_URL}$2" 2>/dev/null)" || out=$'\n000'
  else
    out="$(docker exec "$DOCKHAND_CID" curl -sS -m 600 -X "$1" -w '\n%{http_code}' "${DOCKHAND_LOCAL_URL}$2" 2>/dev/null)" || out=$'\n000'
  fi
  CMS_DOCKHAND_STATUS="${out##*$'\n'}"
  CMS_DOCKHAND_BODY="${out%$'\n'*}"
}

CMS_STACK_NAME="cms-example"
CMS_DOCKHAND_STACK_ID=""

# Dockhand credential (the deploy token) and the git stack built from deploy/compose.yaml. Creating
# the stack also registers the repository. The stack's DEPLOY_TOKEN env var feeds the fetch container.
cms_ensure_dockhand_stack() {
  local environment_id credential_id payload
  DOCKHAND_CID="$(seed_container dockhand)"
  [ -n "$DOCKHAND_CID" ] || die "dockhand is not running"
  cms_dockhand GET /api/environments
  environment_id="$(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r '[.[] | select(.name == "ai-forge")][0].id // empty')"
  [ -n "$environment_id" ] || die "Dockhand has no ai-forge environment; run the Dockhand seed first"

  cms_dockhand GET /api/git/stacks
  CMS_DOCKHAND_STACK_ID="$(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r --arg name "$CMS_STACK_NAME" --argjson env "$environment_id" '[.[] | select(.stackName == $name and .environmentId == $env)][0].id // empty')"
  if [ -n "$CMS_DOCKHAND_STACK_ID" ]; then seed_ok "Dockhand git stack ${CMS_STACK_NAME} (id ${CMS_DOCKHAND_STACK_ID})"; return 0; fi

  cms_dockhand GET /api/git/credentials
  credential_id="$(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r '[.[] | select(.name == "forge-deployer-cms")][0].id // empty')"
  if [ -z "$credential_id" ]; then
    payload="$(jq -nc --rawfile password "${CMS_SECRETS_DIR}/deploy_token" '{name: "forge-deployer-cms", authType: "password", username: "forge-deployer", password: $password}')"
    cms_dockhand POST /api/git/credentials "$payload"
    [ "$CMS_DOCKHAND_STATUS" = "200" ] || [ "$CMS_DOCKHAND_STATUS" = "201" ] || die "creating the Dockhand git credential failed (HTTP ${CMS_DOCKHAND_STATUS})"
    credential_id="$(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r '.id')"
    seed_made "Dockhand git credential forge-deployer-cms"
  fi

  cms_ensure_secret_file "${CMS_SECRETS_DIR}/dockhand_webhook_secret"
  payload="$(jq -nc --arg name "$CMS_STACK_NAME" --argjson environment "$environment_id" --argjson credential "$credential_id" \
    --rawfile token "${CMS_SECRETS_DIR}/deploy_token" --rawfile secret "${CMS_SECRETS_DIR}/dockhand_webhook_secret" '
    {stackName: $name, environmentId: $environment, repoName: $name,
     url: "http://gitea:3000/forge/cms-example.git", branch: "main", credentialId: $credential,
     composePath: "deploy/compose.yaml", webhookEnabled: true, webhookSecret: $secret, forceRedeploy: true,
     envVars: [{key: "DEPLOY_TOKEN", value: $token, isSecret: true}]}')"
  cms_dockhand POST /api/git/stacks "$payload"
  [ "$CMS_DOCKHAND_STATUS" = "200" ] || [ "$CMS_DOCKHAND_STATUS" = "201" ] || die "creating the Dockhand git stack failed (HTTP ${CMS_DOCKHAND_STATUS}): $(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r '.error // empty' 2>/dev/null)"
  CMS_DOCKHAND_STACK_ID="$(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r '.id // empty')"
  [ -n "$CMS_DOCKHAND_STACK_ID" ] || die "Dockhand returned no stack id"
  seed_made "Dockhand git stack ${CMS_STACK_NAME} (id ${CMS_DOCKHAND_STACK_ID})"
}

# Deploys when the site is not serving yet (first seed). Later deploys come from Gitea pushes.
cms_ensure_site_running() {
  local waited=0 state
  state="$(docker inspect --format '{{.State.Status}}' cms-site 2>/dev/null || true)"
  if [ "$state" = "running" ]; then seed_ok "cms-site container running"; return 0; fi
  seed_step "First deploy of ${CMS_STACK_NAME} (pulls images; this can take a few minutes)"
  cms_dockhand POST "/api/git/stacks/${CMS_DOCKHAND_STACK_ID}/deploy" '{}'
  [ "$CMS_DOCKHAND_STATUS" = "200" ] || [ "$CMS_DOCKHAND_STATUS" = "201" ] || die "deploying the Dockhand stack failed (HTTP ${CMS_DOCKHAND_STATUS}): $(printf '%s' "$CMS_DOCKHAND_BODY" | jq -r '.error // empty' 2>/dev/null)"
  while [ "$waited" -lt 300 ]; do
    state="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' cms-site 2>/dev/null || true)"
    if [ "$state" = "healthy" ] || [ "$state" = "running" ]; then seed_made "cms-site container (${state})"; return 0; fi
    sleep 5; waited=$((waited + 5))
  done
  die "cms-site is not running 300s after the deploy; check Dockhand (dockhand.forge.localhost) for the stack logs"
}

# Gitea tells Dockhand about every push to main, signed with the stack's webhook secret.
cms_ensure_deploy_webhook() {
  local url="http://dockhand:3000/api/git/stacks/${CMS_DOCKHAND_STACK_ID}/webhook"
  gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/hooks"
  [ "$GITEA_STATUS" = "200" ] || die "listing webhooks failed (HTTP ${GITEA_STATUS})"
  if printf '%s' "$GITEA_BODY" | jq -e --arg url "$url" 'any(.[]; .config.url == $url)' >/dev/null; then seed_ok "push webhook -> Dockhand stack ${CMS_STACK_NAME}"; return 0; fi
  gitea_token "$(cms_admin_token)" POST "${CMS_REPO_API}/hooks" \
    "$(jq -nc --arg url "$url" --rawfile secret "${CMS_SECRETS_DIR}/dockhand_webhook_secret" \
      '{type: "gitea", active: true, branch_filter: "main", events: ["push"], config: {url: $url, content_type: "json", secret: $secret}}')"
  [ "$GITEA_STATUS" = "201" ] || die "creating the deploy webhook failed (HTTP ${GITEA_STATUS})"
  seed_made "push webhook -> Dockhand stack ${CMS_STACK_NAME}"
}

seed_cms() {
  require_seed_tools
  seed_export_env
  seed_step "CMS example (forge/cms-example)"
  GITEA_CID="$(seed_container gitea)"
  [ -n "$GITEA_CID" ] || die "gitea is not running"
  [ -s "$(cms_admin_token)" ] || die "the Gitea admin token is missing; run the Gitea seed first"
  cms_ensure_oauth_app
  cms_ensure_repo
  cms_ensure_labels
  cms_ensure_milestones
  cms_ensure_issues
  cms_ensure_mention_webhook
  if cms_deploy_enabled; then
    seed_step "CMS example publishing (Dockhand -> Traefik)"
    cms_enable_proxy_write_access
    cms_ensure_deployer
    cms_ensure_dockhand_stack
    cms_ensure_deploy_webhook
    cms_ensure_site_running
  else
    seed_ok "FORGE_ENABLE_CD=0: deploy wiring skipped"
  fi
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_cms
fi
