#!/usr/bin/env bash
# Runs every knowledge smoke test against the running stack. Non-zero if any test fails.
# Prerequisite: the knowledge module is up and healthy
#   (docker compose -f infra/compose/compose.yaml ... -f infra/compose/compose.knowledge.yaml up -d).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
overall=0
for test_script in test-health.sh test-mcp-auth.sh test-gui-gate.sh test-pageindex.sh test-isolation.sh; do
  echo "== ${test_script}"
  bash "${here}/${test_script}" || overall=1
done
if [ "${overall}" -ne 0 ]; then echo "knowledge smoke tests FAILED" >&2; exit 1; fi
echo "knowledge smoke tests passed"
