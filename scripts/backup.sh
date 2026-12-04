#!/usr/bin/env bash
# just backup: archive available persistent volumes to backups/<timestamp>/.
# Volumes are mounted read-only into a throwaway container. Output stays under backups/.
# Note: a file-level copy of a running database is crash-consistent only; stop the
# stack ('just down') first for a clean PostgreSQL snapshot.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_docker_daemon
backup_image="${FORGE_BACKUP_IMAGE:-alpine:3.20}"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
target_dir="${FORGE_BACKUP_ROOT}/${stamp}"

available=""; unavailable=""
for volume in $FORGE_VOLUMES; do
  if resource_exists volume "$volume"; then available="${available} ${volume}"; else unavailable="${unavailable} ${volume}"; fi
done

log "Available persistence modules:${available:- none}"
[ -z "$unavailable" ] || log "Not available (skipped):${unavailable}"
[ -n "$available" ] || die "No ai-forge volumes exist, nothing to back up. Run 'just provision' first."

umask 077
mkdir -p "$target_dir"
for volume in $available; do
  docker run --rm --network none \
    -v "${volume}:/source:ro" -v "${target_dir}:/backup" \
    "$backup_image" tar czf "/backup/${volume}.tar.gz" -C /source . \
    || die "Backup of ${volume} failed; partial output remains in ${target_dir}."
  log "saved    ${target_dir#"$FORGE_ROOT"/}/${volume}.tar.gz"
done
log "backup complete: ${target_dir#"$FORGE_ROOT"/}. Backups may contain secrets; keep them out of Git."
