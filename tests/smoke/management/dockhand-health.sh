#!/usr/bin/env bash
# Dockhand is running, Docker reports it healthy, and its UI answers on port 3000.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service dockhand_id dockhand

health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$dockhand_id")"
if [ "$health" = "healthy" ]; then pass "dockhand container health is healthy"; else fail "dockhand container health is '${health}'"; fi

if docker exec "$dockhand_id" curl -fsS -o /dev/null http://localhost:3000/; then
  pass "dockhand UI answers on :3000"
else
  fail "dockhand UI did not answer on :3000"
fi

if docker inspect -f '{{range .Mounts}}{{.Name}}={{.Destination}} {{end}}' "$dockhand_id" | grep -q 'ai-forge-dockhand=/app/data'; then
  pass "dockhand state volume ai-forge-dockhand mounted at /app/data"
else
  fail "dockhand state volume not mounted at /app/data"
fi
finish
