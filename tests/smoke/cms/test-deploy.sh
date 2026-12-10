#!/usr/bin/env bash
# The live site is the head of forge/cms-example main, and the deploy wiring exists in Dockhand and
# Gitea. Needs the stack up and the CMS seeded. Secrets are read through the seed helpers only.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service gitea_id gitea
require_service dockhand_id dockhand
# shellcheck source=../../../scripts/seed/cms.sh
source "${CMS_REPO_ROOT}/scripts/seed/cms.sh"
GITEA_CID="$gitea_id"

dockhand_get() { docker exec "$dockhand_id" curl -fsS -m 20 "http://127.0.0.1:3000$1"; }

# Dockhand knows the stack, created from the repository over the internal URL.
stack_json="$(dockhand_get /api/git/stacks 2>/dev/null | jq -c '[.[] | select(.stackName == "cms-example")][0] // empty')"
if [ -n "$stack_json" ] && [ "$(printf '%s' "$stack_json" | jq -r '.webhookEnabled')" = "true" ]; then
  pass "Dockhand has the git stack cms-example with its webhook enabled"
else
  fail "Dockhand has no cms-example git stack with the webhook enabled"
fi

# Gitea pushes to main reach that stack over the internal network, signed.
stack_id="$(printf '%s' "$stack_json" | jq -r '.id // empty')"
gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/hooks"
if printf '%s' "$GITEA_BODY" | jq -e --arg url "http://dockhand:3000/api/git/stacks/${stack_id}/webhook" \
     'any(.[]; .config.url == $url and .active == true and .branch_filter == "main" and (.events | index("push") != null))' >/dev/null 2>&1 && [ -n "$stack_id" ]; then
  pass "Gitea push webhook on main targets the Dockhand stack"
else
  fail "no active Gitea push webhook on main targets the Dockhand stack"
fi

# The deploy token can read the repo and cannot write.
deploy_token_file="${CMS_SECRETS_DIR}/deploy_token"
if [ -s "$deploy_token_file" ]; then
  gitea_token "$deploy_token_file" GET "${CMS_REPO_API}"
  read_status="$GITEA_STATUS"
  gitea_token "$deploy_token_file" POST "${CMS_REPO_API}/issues" '{"title":"must fail"}'
  if [ "$read_status" = "200" ] && { [ "$GITEA_STATUS" = "403" ] || [ "$GITEA_STATUS" = "401" ]; }; then pass "forge-deployer token reads the repo and cannot write"; else fail "forge-deployer token scope is wrong (read ${read_status}, write ${GITEA_STATUS})"; fi
else
  fail "deploy token file is missing"
fi

# The live page carries the commit that main points at.
gitea_token "$(cms_admin_token)" GET "${CMS_REPO_API}/branches/main"
head_sha="$(printf '%s' "$GITEA_BODY" | jq -r '.commit.id // empty')"
# Hugo minifies the head and drops the quotes around the meta name, so match the content attribute.
if [ -n "$head_sha" ] && traefik_body cms.forge.localhost / | grep -q "content=\"${head_sha}\""; then
  pass "the live site was built from main at ${head_sha:0:12}"
else
  fail "the live site does not carry the head commit of main (${head_sha:-unknown})"
fi

finish
