#!/usr/bin/env bash
# Seeds the running stack so it is usable without manual setup. Idempotent; credentials are
# generated once and written to ${FORGE_RUNTIME_DIR:-<repo>/.runtime}/seed-summary.txt (mode 600).
#
#   scripts/seed.sh identity   phase 1: LLDAP users/groups (needs only `lldap` running; run it
#                              BEFORE `just up`, because Authelia's startup check needs the bind user)
#   scripts/seed.sh services   phase 3: Gitea (users, tokens, org, repo, runner), Dockhand, Grafana
#                              check; needs the full stack up (`just up`)
#   scripts/seed.sh all        both, in order (the stack must already be up)
#   scripts/seed.sh summary      only rewrite seed-summary.txt and print the URL list
#
# Knowledge (W01-D): nothing needs API seeding. Its secrets come from
# config/knowledge/scripts/generate-secrets.sh and its route is config/identity/traefik/dynamic/60-knowledge.yaml.
# If a real seed step appears (for example vault notes through the MCP endpoint), add
# scripts/seed/knowledge.sh and call it from the services phase.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/seed/lib.sh"
. "${SEED_DIR}/identity.sh"
. "${SEED_DIR}/gitea.sh"
. "${SEED_DIR}/dockhand.sh"
. "${SEED_DIR}/grafana.sh"
. "${SEED_DIR}/summary.sh"

usage() { sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

phase="${1:-}"
case "$phase" in
  identity)
    seed_identity
    seed_write_summary
    ;;
  services)
    seed_gitea
    seed_dockhand
    seed_grafana
    seed_write_summary
    seed_print_summary
    ;;
  all)
    seed_identity
    seed_gitea
    seed_dockhand
    seed_grafana
    seed_write_summary
    seed_print_summary
    ;;
  summary)
    seed_write_summary
    seed_print_summary
    ;;
  -h|--help|help|"") usage; [ -n "$phase" ] || exit 2 ;;
  *) usage >&2; die "unknown phase '${phase}'" ;;
esac
