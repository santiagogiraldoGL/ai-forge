#!/usr/bin/env bash
# Boundaries: no published ports, no Docker socket, vault volume mounted only by obsidian,
# pageindex hardening, and the Obsidian API key is not present in the container environment.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service obsidian_id obsidian
require_service pageindex_id pageindex

for pair in "obsidian:${obsidian_id}" "pageindex:${pageindex_id}"; do
  name="${pair%%:*}"
  id="${pair#*:}"

  bindings="$(docker inspect --format '{{json .HostConfig.PortBindings}}' "${id}" 2>/dev/null || echo unknown)"
  if [ "${bindings}" = "{}" ] || [ "${bindings}" = "null" ]; then pass "${name} publishes no ports"; else fail "${name} port bindings: ${bindings}"; fi

  mount_sources="$(docker inspect --format '{{range .Mounts}}{{.Source}} {{end}}' "${id}" 2>/dev/null || echo unknown)"
  if [[ "${mount_sources}" == *docker.sock* || "${mount_sources}" == "unknown" ]]; then
    fail "${name} mounts the Docker socket (or inspect failed): ${mount_sources}"
  else
    pass "${name} has no Docker socket mount"
  fi
  if docker exec "${id}" test -e /var/run/docker.sock >/dev/null 2>&1; then fail "${name} has /var/run/docker.sock"; else pass "${name} has no /var/run/docker.sock"; fi
done

# Only obsidian may mount the vault volume (its plugin data.json holds the API key).
vault_mounters="$(docker ps -aq | while read -r container; do
  [ -n "${container}" ] || continue
  if docker inspect --format '{{range .Mounts}}{{.Name}} {{end}}' "${container}" 2>/dev/null | grep -qw -- "${FORGE_VAULT_VOLUME}"; then
    docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}}' "${container}" 2>/dev/null
  fi
done | sort -u | tr '\n' ' ')"
if [ "${vault_mounters}" = "obsidian " ]; then
  pass "only the obsidian service mounts ${FORGE_VAULT_VOLUME}"
else
  fail "services mounting ${FORGE_VAULT_VOLUME}: '${vault_mounters}' (expected only obsidian)"
fi

# pageindex hardening.
read_only_root="$(docker inspect --format '{{.HostConfig.ReadonlyRootfs}}' "${pageindex_id}" 2>/dev/null || echo unknown)"
if [ "${read_only_root}" = "true" ]; then pass "pageindex root filesystem is read-only"; else fail "pageindex ReadonlyRootfs='${read_only_root}'"; fi
cap_drop="$(docker inspect --format '{{json .HostConfig.CapDrop}}' "${pageindex_id}" 2>/dev/null || echo unknown)"
if [[ "${cap_drop}" == *'"ALL"'* ]]; then pass "pageindex drops all capabilities"; else fail "pageindex CapDrop=${cap_drop}"; fi
if docker inspect --format '{{json .HostConfig.SecurityOpt}}' "${pageindex_id}" 2>/dev/null | grep -q 'no-new-privileges'; then
  pass "pageindex sets no-new-privileges"
else
  fail "pageindex lacks no-new-privileges"
fi
privileged="$(docker inspect --format '{{.HostConfig.Privileged}}' "${obsidian_id}" 2>/dev/null || echo unknown)"
if [ "${privileged}" = "false" ]; then pass "obsidian is not privileged"; else fail "obsidian Privileged='${privileged}'"; fi

# Secrets arrive as files, not as environment values. grep reads the key from the host file (-f), so
# the value is never placed on a command line.
api_key_file="${KNOWLEDGE_SECRETS_DIR}/obsidian_api_key"
if [ -s "${api_key_file}" ]; then
  if docker inspect --format '{{json .Config.Env}}' "${obsidian_id}" "${pageindex_id}" | grep -qF -f "${api_key_file}"; then
    fail "the Obsidian API key appears in a container environment"
  else
    pass "the Obsidian API key is not in container environment variables"
  fi
else
  fail "host secret file ${api_key_file} missing or empty (run config/knowledge/scripts/generate-secrets.sh)"
fi

finish
