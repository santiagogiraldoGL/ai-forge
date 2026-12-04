#!/usr/bin/env bash
# PageIndex container: unprivileged, projects mount read-only, input validation, honest missing-key error.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service pageindex_id pageindex

uid_inside="$(docker exec "${pageindex_id}" id -u 2>/dev/null || echo unknown)"
if [ "${uid_inside}" != "0" ] && [ "${uid_inside}" != "unknown" ]; then pass "pageindex runs as non-root uid ${uid_inside}"; else fail "pageindex uid is '${uid_inside}'"; fi

if docker exec "${pageindex_id}" sh -c ': > /projects/.forge-smoke-write-probe' >/dev/null 2>&1; then
  fail "pageindex can write to /projects (must be read-only)"
  docker exec "${pageindex_id}" rm -f /projects/.forge-smoke-write-probe >/dev/null 2>&1 || true
else
  pass "pageindex cannot write to /projects"
fi

mount_mode="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/projects"}}{{.RW}}{{end}}{{end}}' "${pageindex_id}" 2>/dev/null || echo unknown)"
if [ "${mount_mode}" = "false" ]; then pass "/projects is mounted read-only (RW=false)"; else fail "/projects mount RW='${mount_mode}'"; fi

if docker exec "${pageindex_id}" sh -c ': > /forge-smoke-rootfs-probe' >/dev/null 2>&1; then fail "root filesystem is writable"; else pass "root filesystem is read-only"; fi
if docker exec "${pageindex_id}" sh -c ': > /data/.forge-smoke-probe && rm -f /data/.forge-smoke-probe' >/dev/null 2>&1; then pass "/data is writable"; else fail "/data is not writable"; fi

expect_exit() { # description expected-code command...
  local description="$1" expected="$2" actual
  shift 2
  docker exec "${pageindex_id}" /usr/local/bin/forge-pageindex "$@" >/dev/null 2>&1
  actual=$?
  if [ "${actual}" -eq "${expected}" ]; then pass "${description} (exit ${actual})"; else fail "${description}: exit ${actual}, expected ${expected}"; fi
}

expect_exit "healthcheck passes" 0 healthcheck
expect_exit "list works" 0 list
expect_exit "path traversal rejected" 4 index ../etc/passwd.pdf
expect_exit "absolute path rejected" 4 index /etc/passwd.pdf
expect_exit "non-PDF extension rejected" 4 index README.md
expect_exit "missing file rejected" 4 index does-not-exist/none.pdf

# Real indexing is not exercised: it calls the LLM provider (cost) and /projects is read-only, so the
# smoke test cannot plant a PDF. Wrapper behaviour for a valid PDF without a key (exit 3) is covered
# by the manual steps in config/knowledge/README.md.
echo "INFO  indexing itself is not exercised by the smoke test"

finish
