#!/usr/bin/env bash
# Run every observability smoke test; non-zero if any fails.
set -uo pipefail
dir="$(cd "$(dirname "$0")" && pwd)"
rc=0
for t in test-health.sh test-dashboards.sh test-log-labels.sh; do
  echo "== $t"
  "$dir/$t" || rc=1
done
exit "$rc"
