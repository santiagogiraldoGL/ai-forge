#!/usr/bin/env bash
# Smoke test for the mkcert certificate served by Traefik (scripts/certs.sh). Needs the stack up.
# Uses openssl s_client only (no HTTP client). The handshake must verify against the mkcert root CA and
# present a certificate covering forge.localhost and *.forge.localhost. Fails closed on any missing piece.
set -uo pipefail

bind_address="${FORGE_BIND_ADDRESS:-127.0.0.1}"
https_port="${FORGE_HTTPS_PORT:-8443}"
failures=0

pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1" >&2; failures=$((failures + 1)); }

command -v openssl >/dev/null 2>&1 || { echo "FAIL  openssl not installed" >&2; exit 1; }
mkcert_bin="$(command -v mkcert || true)"
[ -n "$mkcert_bin" ] || [ ! -x /opt/homebrew/bin/mkcert ] || mkcert_bin=/opt/homebrew/bin/mkcert
[ -n "$mkcert_bin" ] || { echo "FAIL  mkcert not installed (run: bash scripts/certs.sh)" >&2; exit 1; }
root_ca="$("$mkcert_bin" -CAROOT)/rootCA.pem"
[ -s "$root_ca" ] || { echo "FAIL  mkcert root CA missing: ${root_ca} (run: bash scripts/certs.sh)" >&2; exit 1; }

for server_name in forge.localhost git.forge.localhost auth.forge.localhost; do
  handshake="$(openssl s_client -connect "${bind_address}:${https_port}" -servername "$server_name" \
    -CAfile "$root_ca" -verify_hostname "$server_name" </dev/null 2>&1)"
  if printf '%s' "$handshake" | grep -q 'Verify return code: 0 (ok)' && printf '%s' "$handshake" | grep -q 'mkcert development certificate'; then
    pass "${server_name}: mkcert certificate verifies against the local CA"
  else
    fail "${server_name}: certificate is not the mkcert certificate or does not verify (is Traefik restarted with the certs mounted?)"
  fi
done

if [ "$failures" -ne 0 ]; then echo "${failures} check(s) failed" >&2; exit 1; fi
echo "all checks passed"
