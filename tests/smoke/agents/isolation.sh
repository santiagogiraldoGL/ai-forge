#!/usr/bin/env bash
# Agent containers have no Docker socket, no published ports, only the exec network, bounded
# resources, a read-only root and no extra capabilities. Requires the stack to be up.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service opencode_id opencode-api
require_service claude_id claude-api

for pair in "opencode-api:${opencode_id}" "claude-api:${claude_id}"; do
  name="${pair%%:*}"; id="${pair#*:}"

  mounts="$(docker inspect -f '{{range .Mounts}}{{.Source}} {{.Destination}}{{"\n"}}{{end}}' "$id")"
  if printf '%s' "$mounts" | grep -q 'docker.sock'; then fail "$name mounts a Docker socket"; else pass "$name has no Docker socket mount"; fi
  if docker exec "$id" test -e /var/run/docker.sock; then fail "$name can see /var/run/docker.sock"; else pass "$name cannot see /var/run/docker.sock"; fi

  ports="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$id")"
  if printf '%s' "$ports" | grep -q 'HostPort'; then fail "$name publishes host ports: $ports"; else pass "$name publishes no host ports"; fi

  networks="$(docker inspect -f '{{range $n, $_ := .NetworkSettings.Networks}}{{$n}} {{end}}' "$id")"
  if [ "$networks" = "ai-forge-exec " ]; then pass "$name is attached to ai-forge-exec only"; else fail "$name networks are '${networks}', expected only ai-forge-exec"; fi

  memory="$(docker inspect -f '{{.HostConfig.Memory}}' "$id")"
  pids="$(docker inspect -f '{{.HostConfig.PidsLimit}}' "$id")"
  nano_cpus="$(docker inspect -f '{{.HostConfig.NanoCpus}}' "$id")"
  if [ "${memory:-0}" -gt 0 ] && [ "${nano_cpus:-0}" -gt 0 ] && [ "${pids:-0}" -gt 0 ]; then
    pass "$name has memory/cpu/pids limits (${memory}B, ${nano_cpus} nanocpus, ${pids} pids)"
  else fail "$name resource limits missing (memory=${memory} nanocpus=${nano_cpus} pids=${pids})"; fi

  if [ "$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' "$id")" = "true" ]; then pass "$name root filesystem is read-only"; else fail "$name root filesystem is writable"; fi
  if [ "$(docker inspect -f '{{.HostConfig.Privileged}}' "$id")" = "false" ]; then pass "$name is not privileged"; else fail "$name is privileged"; fi
  if [ "$(docker inspect -f '{{json .HostConfig.CapDrop}}' "$id")" = '["ALL"]' ]; then pass "$name drops all capabilities"; else fail "$name does not drop all capabilities"; fi

  uid="$(docker exec "$id" id -u 2>/dev/null)"
  if [ "$uid" = "10001" ]; then pass "$name runs as uid 10001"; else fail "$name runs as uid '${uid}'"; fi

  # The projects volume must be read-only; per-run workspaces must be a separate writable mount.
  if docker inspect -f '{{range .Mounts}}{{.Name}}={{.Destination}}={{.RW}}{{"\n"}}{{end}}' "$id" | grep -qx 'ai-forge-projects=/projects=false'; then
    pass "$name mounts ai-forge-projects read-only at /projects"
  else fail "$name does not mount ai-forge-projects read-only at /projects"; fi
  if docker exec "$id" sh -c 'touch /projects/.write-test 2>/dev/null'; then fail "$name can write to /projects"; docker exec "$id" rm -f /projects/.write-test; else pass "$name cannot write to /projects"; fi
  if docker exec "$id" sh -c 'd=/workspaces/smoke-$$; mkdir "$d" && touch "$d/f" && rm -r "$d"'; then pass "$name can create a private run workspace"; else fail "$name cannot create a run workspace under /workspaces"; fi
done
finish
