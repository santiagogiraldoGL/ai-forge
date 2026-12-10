#!/usr/bin/env bash
# Shared helpers for the CMS smoke tests. Source, do not execute. Reuses the management helpers
# (pass/fail/finish, require_docker, require_service); every check fails closed.
# shellcheck source=../management/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../management/lib.sh"

CMS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# Request through Traefik with a Host header, from inside the gitea container (edge network).
# Prints the response headers; the body is available with traefik_body.
traefik_headers() { # host path
  docker exec "$(service_container gitea)" curl -ks -o /dev/null -D - -m 15 -H "Host: $1" "https://traefik:8443$2" | tr -d '\r'
}
traefik_body() { # host path
  docker exec "$(service_container gitea)" curl -ks -m 15 -H "Host: $1" "https://traefik:8443$2"
}
