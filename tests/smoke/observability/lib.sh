#!/usr/bin/env bash
# Shared helpers for observability smoke tests. Source, do not execute.
# Every failure path exits non-zero; an unreachable service can never pass.
set -euo pipefail

FORGE_PROJECT="${FORGE_PROJECT:-ai-forge}"
FORGE_APP_NETWORK="${FORGE_APP_NETWORK:-ai-forge-app}"
# Pinned probe image used to reach services on the private app network (no published ports).
FORGE_SMOKE_CURL_IMAGE="${FORGE_SMOKE_CURL_IMAGE:-curlimages/curl:8.11.1}"

FAILURES=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1" >&2; FAILURES=$((FAILURES + 1)); }
finish() {
  if [ "$FAILURES" -ne 0 ]; then printf '%s check(s) failed\n' "$FAILURES" >&2; exit 1; fi
  printf 'all checks passed\n'
}

require_docker() {
  command -v docker >/dev/null 2>&1 || { echo "FAIL  docker CLI not found" >&2; exit 1; }
  docker info >/dev/null 2>&1 || { echo "FAIL  docker daemon not reachable" >&2; exit 1; }
}

# probe [-u user:pass] URL...: GET via ephemeral curl container on the app network.
# Prints "<http_code>\n<body>"; http_code is 000 when the connection fails.
probe() {
  local auth=()
  if [ "${1:-}" = "-u" ]; then auth=(-u "$2"); shift 2; fi
  docker run --rm --network "$FORGE_APP_NETWORK" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true "$FORGE_SMOKE_CURL_IMAGE" \
    -sS --max-time 10 -o /dev/stdout -w '\n%{http_code}' ${auth[@]+"${auth[@]}"} "$1" 2>/dev/null \
    | awk '{a[NR]=$0} END{ if (NR==0) {print "000"; exit} print a[NR]; for(i=1;i<NR;i++) print a[i] }' \
    || echo 000
}
probe_code() { probe "$@" | head -n 1; }
probe_body() { probe "$@" | tail -n +2; }

service_container() {
  docker ps -q --filter "label=com.docker.compose.project=${FORGE_PROJECT}" \
    --filter "label=com.docker.compose.service=$1" | head -n 1
}

# retry SECONDS CMD...: rerun until success or timeout.
retry() {
  local deadline=$((SECONDS + $1)); shift
  until "$@"; do
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 3
  done
}
