#!/usr/bin/env bash
# Dockhand needs ENCRYPTION_KEY to be base64 of exactly 32 bytes (`openssl rand -base64 32`). It starts
# fine with any other value and only fails when it first stores a secret (a git credential, for
# example, answers HTTP 500), so the key is checked here instead of waiting for that failure.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=../../../scripts/lib.sh
source "${repo_root}/scripts/lib.sh"

decoded_bytes() { printf '%s' "$1" | openssl base64 -d -A 2>/dev/null | wc -c | tr -d ' '; }

if grep -q 'openssl rand -base64 32' "${repo_root}/scripts/workshop.sh" && ! grep -q 'DOCKHAND_ENCRYPTION_KEY="\$(openssl rand -hex' "${repo_root}/scripts/workshop.sh"; then
  pass "workshop.sh generates the Dockhand key with openssl rand -base64 32"
else
  fail "workshop.sh does not generate the Dockhand key with openssl rand -base64 32"
fi

if [ ! -f "$FORGE_ENV_FILE" ]; then
  fail "no .env to check (${FORGE_ENV_FILE})"
else
  key="$(env_value DOCKHAND_ENCRYPTION_KEY)"
  if [ -n "$key" ] && [ "$(decoded_bytes "$key")" = "32" ]; then
    pass "DOCKHAND_ENCRYPTION_KEY in .env decodes to 32 bytes"
  else
    fail "DOCKHAND_ENCRYPTION_KEY in .env does not decode to 32 bytes (Dockhand cannot store credentials); re-run scripts/seed.sh services to replace it"
  fi
fi

finish
