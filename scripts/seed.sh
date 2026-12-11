#!/usr/bin/env bash
# Seeds the running stack so it is usable without manual setup. Idempotent; logins and tokens are
# written to ${FORGE_RUNTIME_DIR:-<repo>/.runtime}/seed-summary.txt (mode 600).
#
#   scripts/seed.sh identity   phase 1: LLDAP users/groups (needs only `lldap` running; run it
#                              BEFORE `just up`, because Authelia's startup check needs the bind user)
#   scripts/seed.sh services   phase 3: Gitea (users, tokens, org, repo, runner), Dockhand, the CMS example
#                              repo (forge/cms-example: site, labels, backlog, mention webhook), Grafana
#                              login, Obsidian (drops its own web login); needs the full stack up (`just up`)
#   scripts/seed.sh all        both, in order (the stack must already be up)
#   scripts/seed.sh summary      only rewrite seed-summary.txt and print the URL list
#
# Knowledge (W01-D): the Obsidian web UI has no login of its own (Authelia is the gate; see scripts/seed/knowledge.sh);
# its other secrets come from config/knowledge/scripts/generate-secrets.sh and its route is
# config/identity/traefik/dynamic/60-knowledge.yaml.
#
# Logins are deliberately weak (username = password; LLDAP admin is adminadmin because LLDAP needs 8+
# characters): this is a throwaway local exercise stack published on 127.0.0.1 only. Tokens and
# internal service secrets stay random.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/seed/lib.sh"
. "${SEED_DIR}/identity.sh"
. "${SEED_DIR}/gitea.sh"
. "${SEED_DIR}/dockhand.sh"
. "${SEED_DIR}/cms.sh"
. "${SEED_DIR}/cms-deploy.sh"
. "${SEED_DIR}/grafana.sh"
. "${SEED_DIR}/knowledge.sh"
. "${SEED_DIR}/summary.sh"

usage() { sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

# The services phase, in dependency order (Gitea before the CMS repo, the CMS repo before its deploy).
seed_services() {
  seed_gitea
  seed_dockhand
  seed_cms
  seed_cms_deploy
  seed_grafana
  seed_knowledge
  seed_write_summary
  seed_print_summary
}

phase="${1:-}"
case "$phase" in
  identity)
    seed_identity
    seed_write_summary
    ;;
  services)
    seed_services
    ;;
  all)
    seed_identity
    seed_services
    ;;
  summary)
    seed_write_summary
    seed_print_summary
    ;;
  -h|--help|help|"") usage; [ -n "$phase" ] || exit 2 ;;
  *) usage >&2; die "unknown phase '${phase}'" ;;
esac
