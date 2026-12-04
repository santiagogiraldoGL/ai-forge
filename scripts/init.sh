#!/usr/bin/env bash
# just init: verify prerequisites, create ignored local config, prepare local paths.
# Idempotent: never overwrites an existing .env and never generates credentials.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

missing=0
check_tool() {
  local name="$1" hint="$2"
  if command -v "$name" >/dev/null 2>&1; then
    log "ok       ${name}"
  else
    log "MISSING  ${name} -- ${hint}"
    missing=1
  fi
}

log "Checking prerequisites"
check_tool git "https://git-scm.com/downloads"
check_tool docker "https://docs.docker.com/get-docker/"
check_tool terraform "brew install terraform"
check_tool just "brew install just"
if command -v docker >/dev/null 2>&1; then
  if docker compose version >/dev/null 2>&1; then
    log "ok       docker compose v2"
  else
    log "MISSING  docker compose v2 -- upgrade Docker or install the compose plugin"
    missing=1
  fi
fi
[ "$missing" -eq 0 ] || die "Install the missing prerequisites above, then re-run 'just init'."

if [ -f "$FORGE_ENV_FILE" ]; then
  log "kept     .env already exists (not overwritten)"
else
  [ -f "$FORGE_ENV_TEMPLATE" ] \
    || die "Missing .env.example. It is delivered by task W00-C; merge it, then re-run 'just init'."
  cp "$FORGE_ENV_TEMPLATE" "$FORGE_ENV_FILE"
  chmod 600 "$FORGE_ENV_FILE"
  log "created  .env from .env.example (mode 600). Edit it and set secret values locally."
fi

# Safety: refuse to continue if .env could be committed.
if git -C "$FORGE_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  git -C "$FORGE_ROOT" check-ignore -q .env \
    || die ".env is not ignored by Git. Add '.env' to .gitignore before continuing."
  if git -C "$FORGE_ROOT" ls-files --error-unmatch .env >/dev/null 2>&1; then
    die ".env is tracked by Git. Run 'git rm --cached .env' and rotate any secrets it contained."
  fi
fi

mkdir -p "$FORGE_RUNTIME_DIR" "$FORGE_BACKUP_ROOT"
chmod 700 "$FORGE_BACKUP_ROOT"
log "ready    .runtime/ and backups/ (both Git-ignored)"

data_dir="$(env_value FORGE_DATA_DIR)"
if [ -n "$data_dir" ]; then
  case "$data_dir" in
    /*)
      if mkdir -p "$data_dir" 2>/dev/null; then
        log "ready    FORGE_DATA_DIR=${data_dir}"
      else
        warn "cannot create FORGE_DATA_DIR=${data_dir}. Set a writable absolute path in .env (template placeholder?)."
      fi ;;
    *)  die "FORGE_DATA_DIR must be an absolute path (got '${data_dir}'). Fix it in .env." ;;
  esac
else
  log "skipped  FORGE_DATA_DIR is not set in .env (optional)"
fi

log "init complete. Next: just plan, just provision, just up"
