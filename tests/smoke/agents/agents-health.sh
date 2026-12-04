#!/usr/bin/env bash
# Both agent services run, report healthy, answer on their API, and enforce authentication.
# Requires the stack to be up (`just up`). Exits non-zero on any failure or if a service is down.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service opencode_id opencode-api
require_service claude_id claude-api

for pair in "opencode-api:${opencode_id}" "claude-api:${claude_id}"; do
  name="${pair%%:*}"; id="${pair#*:}"
  health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$id")"
  if [ "$health" = "healthy" ]; then pass "$name container health is healthy"; else fail "$name container health is '${health}'"; fi
done

# OpenCode: unauthenticated requests are refused (401), authenticated health is true.
status="$(docker exec "$opencode_id" node -e "fetch('http://127.0.0.1:4096/global/health').then(r=>console.log(r.status)).catch(()=>console.log('000'))" 2>/dev/null)"
if [ "$status" = "401" ]; then pass "opencode-api rejects unauthenticated requests (401)"; else fail "opencode-api unauthenticated status was '${status}', expected 401"; fi
if docker exec "$opencode_id" node /usr/local/bin/healthcheck.mjs; then pass "opencode-api authenticated /global/health is healthy"; else fail "opencode-api authenticated health check failed"; fi

# Claude API: /healthz is open, /v1/runs requires the bearer token.
body="$(docker exec "$claude_id" node -e "fetch('http://127.0.0.1:8090/healthz').then(r=>r.text()).then(console.log).catch(()=>{})" 2>/dev/null)"
case "$body" in *'"status":"ok"'*) pass "claude-api /healthz reports ok";; *) fail "claude-api /healthz returned '${body}'";; esac
status="$(docker exec "$claude_id" node -e "fetch('http://127.0.0.1:8090/v1/runs',{method:'POST',body:'{}'}).then(r=>console.log(r.status)).catch(()=>console.log('000'))" 2>/dev/null)"
if [ "$status" = "401" ]; then pass "claude-api /v1/runs rejects missing token (401)"; else fail "claude-api /v1/runs without token returned '${status}', expected 401"; fi
finish
