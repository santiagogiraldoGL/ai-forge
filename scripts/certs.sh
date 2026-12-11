#!/usr/bin/env bash
# Creates a locally trusted TLS certificate for the stack with mkcert (https://github.com/FiloSottile/mkcert).
# Covers forge.localhost, *.forge.localhost, localhost, 127.0.0.1 and ::1. Traefik serves it as its
# default certificate (config/identity/traefik/dynamic/00-tls.yaml), so browsers that trust the mkcert
# root CA show no warning.
#
# Files go to ${FORGE_RUNTIME_DIR:-<repo>/.runtime}/certs (git-ignored; the private key never enters Git).
# Idempotent: nothing is regenerated while the certificate is valid for more than 30 days, covers every
# name and was issued by the current mkcert root CA.
#
# This script never runs `mkcert -install`, never uses sudo and never touches a trust store. Trusting the
# root CA changes the macOS keychain and asks for your password, so you run it yourself (printed at the end).
#   bash scripts/certs.sh            create or refresh the certificate, print the next steps
#   bash scripts/certs.sh --check    only report whether the root CA is trusted (exit 0 trusted, 1 not)
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CERT_NAMES=(forge.localhost "*.forge.localhost" localhost 127.0.0.1 ::1)
CERT_DIR="${FORGE_RUNTIME_DIR}/certs"
CERT_FILE="${CERT_DIR}/forge.pem"
KEY_FILE="${CERT_DIR}/forge-key.pem"
RENEW_BEFORE_SECONDS=$((30 * 24 * 3600))

# Prefers PATH, then the Apple Silicon Homebrew prefix (plain `brew` can run under Rosetta).
find_mkcert() {
  if command -v mkcert >/dev/null 2>&1; then command -v mkcert
  elif [ -x /opt/homebrew/bin/mkcert ]; then echo /opt/homebrew/bin/mkcert
  fi
}

install_mkcert() {
  if [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] && [ -x /opt/homebrew/bin/brew ]; then
    log "mkcert is missing; installing it with: arch -arm64 /opt/homebrew/bin/brew install mkcert"
    arch -arm64 /opt/homebrew/bin/brew install mkcert
  elif command -v brew >/dev/null 2>&1; then
    log "mkcert is missing; installing it with: brew install mkcert"
    brew install mkcert
  else
    die "mkcert is not installed. On Apple Silicon run: arch -arm64 /opt/homebrew/bin/brew install mkcert (other systems: https://github.com/FiloSottile/mkcert#installation)"
  fi
}

# Succeeds when the certificate exists, is valid for more than 30 days, lists every name, and chains to the root CA.
certificate_is_current() { # root_ca_file
  local text name
  [ -s "$CERT_FILE" ] && [ -s "$KEY_FILE" ] || return 1
  openssl x509 -in "$CERT_FILE" -noout -checkend "$RENEW_BEFORE_SECONDS" >/dev/null 2>&1 || return 1
  openssl verify -CAfile "$1" "$CERT_FILE" >/dev/null 2>&1 || return 1
  text="$(openssl x509 -in "$CERT_FILE" -noout -ext subjectAltName 2>/dev/null)" || return 1
  for name in "${CERT_NAMES[@]}"; do
    case "$name" in
      ::1) name="0:0:0:0:0:0:0:1" ;;
      [0-9]*.[0-9]*.[0-9]*.[0-9]*) name="IP Address:${name}" ;;
      *) name="DNS:${name}" ;;
    esac
    printf '%s' "$text" | grep -qF "$name" || return 1
  done
}

# Read-only trust check: asks macOS whether the root CA is trusted for SSL. Changes nothing.
root_ca_is_trusted() { # root_ca_file
  [ "$(uname -s)" = Darwin ] || return 1
  [ -s "$1" ] && security verify-cert -c "$1" -p ssl >/dev/null 2>&1
}

mkcert_bin="$(find_mkcert)"
if [ "${1:-}" = "--check" ]; then
  [ -n "$mkcert_bin" ] || { log "mkcert is not installed"; exit 1; }
  root_ca="$("$mkcert_bin" -CAROOT)/rootCA.pem"
  if root_ca_is_trusted "$root_ca"; then log "mkcert root CA is trusted by this system"; exit 0; fi
  log "mkcert root CA is NOT trusted yet"; exit 1
fi

if [ -z "$mkcert_bin" ]; then install_mkcert; mkcert_bin="$(find_mkcert)"; fi
[ -n "$mkcert_bin" ] || die "mkcert is still not available after the install attempt."
require_command openssl "Install OpenSSL."

root_ca="$("$mkcert_bin" -CAROOT)/rootCA.pem"
mkdir -p "$CERT_DIR"
chmod 755 "$CERT_DIR"

if [ -s "$root_ca" ] && certificate_is_current "$root_ca"; then
  log "certificate is current, nothing to do: ${CERT_FILE}"
else
  log "generating certificate for: ${CERT_NAMES[*]}"
  # Without -install mkcert only writes files: the root CA into its CAROOT (if absent) and the pair below.
  "$mkcert_bin" -cert-file "$CERT_FILE" -key-file "$KEY_FILE" "${CERT_NAMES[@]}" \
    || die "mkcert failed to create the certificate."
  # Traefik runs as uid 65532 and reads the key through a read-only bind mount; the directory is
  # private to this machine and git-ignored, so the pair is world-readable on this host only.
  chmod 644 "$CERT_FILE" "$KEY_FILE"
  root_ca="$("$mkcert_bin" -CAROOT)/rootCA.pem"
  log "wrote ${CERT_FILE} and ${KEY_FILE} (git-ignored). Restart Traefik to load it: just up"
fi

log ""
if root_ca_is_trusted "$root_ca"; then
  log "The mkcert root CA is already trusted by this system. Restart Brave if it still shows a warning."
else
  cat <<TRUST_STEPS
NEXT STEP, run this yourself (it modifies the macOS trust store and asks for your password):

    mkcert -install

Then fully quit and reopen Brave (Cmd+Q) so it reloads the trust store.
Verify:    bash scripts/certs.sh --check
           openssl s_client -connect 127.0.0.1:${FORGE_HTTPS_PORT:-8443} -servername git.forge.localhost -CAfile "${root_ca}" </dev/null | grep 'Verify return code'
Uninstall: mkcert -uninstall   (removes the root CA from the trust stores; delete $(dirname "$root_ca") to destroy the CA itself)
Firefox:   mkcert -install also covers Firefox if its NSS profile is present; restart Firefox afterwards.
TRUST_STEPS
fi
