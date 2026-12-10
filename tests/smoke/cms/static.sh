#!/usr/bin/env bash
# Offline checks of the platform files behind the CMS publishing path (no stack needed).
# The deploy path widens the Docker socket proxy, so the defaults and the exposure are pinned here.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

management="${CMS_REPO_ROOT}/infra/compose/compose.management.yaml"
scm="${CMS_REPO_ROOT}/infra/compose/compose.scm.yaml"
sites="${CMS_REPO_ROOT}/config/identity/traefik/dynamic/80-sites.yaml"
stack="${CMS_REPO_ROOT}/seed/templates/cms-example/deploy/compose.yaml"

expect() { # description command...
  local description="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

# Write access of the socket proxy stays opt-in: every write flag defaults to 0.
expect "proxy POST defaults to 0" grep -q 'POST: \${DOCKHAND_PROXY_POST:-0}' "$management"
expect "proxy DELETE is configurable and defaults to 0" grep -q 'DELETE: \${DOCKHAND_PROXY_DELETE:-0}' "$management"
expect "proxy BUILD stays 0 (the stack uses prebuilt images)" grep -q 'BUILD: "0"' "$management"
expect "proxy EXEC stays 0" grep -q 'EXEC: "0"' "$management"

# Traefik routes: the site is public read, /admin is behind Authelia, Dockhand gets no new exposure.
expect "80-sites.yaml routes cms.forge.localhost to the cms-site container" grep -q 'http://cms-site:80' "$sites"
expect "80-sites.yaml has a router for the site host" grep -q 'Host(`cms.forge.localhost`)' "$sites"
expect "the admin router matches /admin and uses authelia" bash -c "grep -A8 'cms-admin:' '$sites' | grep -q 'PathPrefix' && grep -A8 'cms-admin:' '$sites' | grep -q 'authelia'"
expect "the public site router does not use authelia" bash -c "! grep -A6 '^    cms:' '$sites' | grep -q 'authelia'"
expect "80-sites.yaml has no route to Dockhand (no host rule, no upstream)" bash -c "! grep -Eq 'dockhand\\.forge|//dockhand' '$sites'"

# Decap in the browser calls the Gitea API cross-origin from the site host.
expect "gitea allows CORS only from the site origin" bash -c "grep -q 'GITEA__cors__ENABLED: \"true\"' '$scm' && grep -q 'GITEA__cors__ALLOW_DOMAIN: https://cms.forge.localhost' '$scm'"

# The Dockhand stack: pinned prebuilt images, no build, no host paths.
# The fetch container clones into a fresh named volume whose owner differs from the git user, so git
# refuses the directory ("dubious ownership") unless /src is marked safe before the clone.
expect "fetch marks /src as a safe git directory before cloning" awk '!safe && /safe\.directory \/src/ {safe = NR} !clone && /clone / {clone = NR} END {exit !(safe && clone && safe < clone)}' "$stack"

# A service-level `build:` key sits at exactly 4 spaces of indent. The service named build sits at 2
# and `depends_on: build:` at 6, neither is a build instruction.
expect "deploy stack has no build: key inside a service" bash -c "! grep -Eq '^ {4}build:' '$stack'"
expect "deploy stack has no host bind mounts" bash -c "! grep -Eq '^\s+- (/|\.|~)' '$stack'"
expect "deploy stack images all carry a tag and none is :latest" bash -c "grep -E '^\s+image:' '$stack' | grep -q . && ! grep -E '^\s+image:' '$stack' | grep -Ev 'image: [^: ]+:[^: ]+\$' | grep -q . && ! grep -Eq 'image: .*:latest' '$stack'"

finish
