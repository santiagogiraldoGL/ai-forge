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
# The publishing path (how the site gets deployed) lives in
# scripts/seed/cms-deploy.sh; this file only talks to Gitea.
# shellcheck source=gitea.sh
. "$(dirname "${BASH_SOURCE[0]}")/gitea.sh"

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
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_cms
fi
