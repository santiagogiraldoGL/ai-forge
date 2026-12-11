#!/usr/bin/env bash
# CMS example publishing (phase 3, after scripts/seed/cms.sh): the read-only deployer bot, the
# Dockhand git stack, write access on the Docker socket proxy and the push webhook that turns a merge
# to main into a redeploy at https://cms.forge.localhost. Needs the stack up, seed_gitea, seed_dockhand
# and seed_cms done. Idempotent. FORGE_ENABLE_CD=0 skips all of it.
# shellcheck source=cms.sh
. "$(dirname "${BASH_SOURCE[0]}")/cms.sh"
# shellcheck source=dockhand.sh
. "$(dirname "${BASH_SOURCE[0]}")/dockhand.sh"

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
  gitea_ensure_token forge-deployer "$password_file" cms-deploy-seed read:repository "${CMS_SECRETS_DIR}/deploy_token" 600 "$CMS_REPO_API" || true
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


seed_cms_deploy() {
  if ! cms_deploy_enabled; then
    seed_ok "FORGE_ENABLE_CD=0: deploy wiring skipped"
    return 0
  fi
  require_seed_tools
  seed_export_env
  GITEA_CID="$(seed_container gitea)"
  [ -n "$GITEA_CID" ] || die "gitea is not running"
  [ -s "$(cms_admin_token)" ] || die "the Gitea admin token is missing; run the Gitea seed first"
  seed_step "CMS example publishing (Dockhand -> Traefik)"
  cms_enable_proxy_write_access
  cms_ensure_deployer
  cms_ensure_dockhand_stack
  cms_ensure_deploy_webhook
  cms_ensure_site_running
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_cms_deploy
fi
