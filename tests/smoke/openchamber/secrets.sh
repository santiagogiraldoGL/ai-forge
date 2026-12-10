#!/usr/bin/env bash
# Offline test of config/openchamber/scripts/generate-secrets.sh: the UI password is a fixed demo
# login ("openchamber", overridable with FORGE_OPENCHAMBER_UI_PASSWORD) enforced on every run, and the
# script never prints it. Runs the script from a scratch copy of the tree; touches nothing real.
set -uo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
failures=0
fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }
pass() { printf 'PASS  %s\n' "$1"; }

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/config/openchamber/scripts"
cp "$repo_root/config/openchamber/scripts/generate-secrets.sh" "$scratch/config/openchamber/scripts/"
script="$scratch/config/openchamber/scripts/generate-secrets.sh"
secret="$scratch/.runtime/secrets/openchamber/ui_password"

output="$(env -u FORGE_OPENCHAMBER_UI_PASSWORD bash "$script" 2>&1)"
[ "$(cat "$secret" 2>/dev/null)" = "openchamber" ] && pass "fresh seed writes the demo password" || fail "fresh seed must write 'openchamber'"
marked="$(FORGE_OPENCHAMBER_UI_PASSWORD='Zq9-unique-marker' bash "$script" 2>&1)"
printf '%s' "$marked" | grep -q 'Zq9-unique-marker' && fail "output must not print the password" || pass "output does not print the password"

printf 'old-random-value' > "$secret"
env -u FORGE_OPENCHAMBER_UI_PASSWORD bash "$script" >/dev/null 2>&1
[ "$(cat "$secret")" = "openchamber" ] && pass "re-seed replaces an earlier generated password" || fail "re-seed must replace the old value with 'openchamber'"

FORGE_OPENCHAMBER_UI_PASSWORD='custom pass' bash "$script" >/dev/null 2>&1
[ "$(cat "$secret")" = "custom pass" ] && pass "FORGE_OPENCHAMBER_UI_PASSWORD overrides the default" || fail "the override variable must win"

[ "$(stat -f %Lp "$secret" 2>/dev/null || stat -c %a "$secret")" = "644" ] && pass "secret file is 0644 (readable by uid 1000)" || fail "secret file must be 0644"
for dir in claude cache opencode-config workspaces; do
  [ -d "$scratch/.runtime/openchamber/$dir" ] || fail "state directory $dir is missing"
done
pass "state directories exist"

[ "$failures" -eq 0 ] && echo "all checks passed" || { printf '%s check(s) failed\n' "$failures" >&2; exit 1; }
