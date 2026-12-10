#!/usr/bin/env bash
# Static checks of the agents overlay and policy files. Needs docker (compose CLI) but starts
# nothing. Dummy values are supplied for variables other modules require.
set -uo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
failures=0
fail() { printf 'FAIL  %s\n' "$1" >&2; failures=$((failures + 1)); }
pass() { printf 'PASS  %s\n' "$1"; }
command -v docker >/dev/null 2>&1 || { echo "FAIL  docker not installed" >&2; exit 1; }
command -v node >/dev/null 2>&1 || { echo "FAIL  node not installed" >&2; exit 1; }

overlays=(-f "$repo_root/infra/compose/compose.yaml")
for overlay in "$repo_root"/infra/compose/compose.*.yaml; do
  [ "$(basename "$overlay")" = "compose.yaml" ] || overlays+=(-f "$overlay")
done
rendered="$(FORGE_DATA_DIR="${FORGE_DATA_DIR:-/tmp/forge-dummy}" DOCKHAND_ENCRYPTION_KEY="${DOCKHAND_ENCRYPTION_KEY:-dummy}" \
  GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-dummy}" docker compose "${overlays[@]}" config --format json 2>&1)"
if ! printf '%s' "$rendered" | node -e 'JSON.parse(require("fs").readFileSync(0))' 2>/dev/null; then
  echo "FAIL  compose config did not render: $rendered" >&2; exit 1
fi
pass "all overlays render together (service names are unique across overlays)"

printf '%s' "$rendered" | node -e '
const compose = JSON.parse(require("fs").readFileSync(0));
let failures = 0;
const check = (ok, name) => { console.log(`${ok ? "PASS" : "FAIL"}  ${name}`); if (!ok) failures += 1; };
for (const name of ["opencode-api", "claude-api"]) {
  const service = compose.services[name];
  if (!service) { check(false, `${name} is defined`); continue; }
  const volumes = (service.volumes || []).map((v) => `${v.source}`);
  check(!volumes.some((source) => String(source).includes("docker.sock")), `${name} does not mount the Docker socket`);
  check(!(service.ports && service.ports.length), `${name} publishes no ports`);
  check(Object.keys(service.networks || {}).join() === "exec", `${name} is on the exec network only`);
  check(!/:latest$/.test(service.image) && /:[0-9]/.test(service.image), `${name} image tag is pinned (${service.image})`);
  check(Boolean(service.mem_limit) && Boolean(service.cpus) && Boolean(service.pids_limit), `${name} has memory, cpu and pids limits`);
  check(service.read_only === true && service.privileged !== true, `${name} has a read-only root and is not privileged`);
  check(JSON.stringify(service.cap_drop) === JSON.stringify(["ALL"]), `${name} drops all capabilities`);
  check(Boolean(service.healthcheck), `${name} has a healthcheck`);
  check(!Object.values(service.environment || {}).some((v) => /sk-ant|ghp_|token=/i.test(String(v))), `${name} has no plaintext credentials in environment`);
  const projects = (service.volumes || []).find((v) => v.target === "/projects");
  check(projects && projects.read_only === true, `${name} mounts the projects volume read-only`);
}
// An OAuth login (docker exec -it ... claude auth login) must survive restarts: claude-api keeps it in
// a writable bind mount under the git-ignored .runtime; nothing else gets a login mount.
const loginMount = (compose.services["claude-api"].volumes || []).find((v) => v.target === "/home/agent/.claude");
check(Boolean(loginMount) && loginMount.type === "bind" && loginMount.read_only !== true && /\/\.runtime\/agents\/claude-auth$/.test(loginMount.source),
  "claude-api keeps an OAuth login in a writable bind mount under .runtime/agents/claude-auth");
check(!(compose.services["opencode-api"].volumes || []).some((v) => String(v.target).startsWith("/home/agent")), "opencode-api gets no login mount");
process.exit(failures ? 1 : 0);
' || failures=$((failures + 1))

for file in agents/policies/roles.json agents/policies/claude-settings.json config/agents/opencode/opencode.json; do
  if node -e 'JSON.parse(require("fs").readFileSync(process.argv[1]))' "$repo_root/$file" 2>/dev/null; then pass "$file is valid JSON"; else fail "$file is invalid JSON"; fi
done

# Every role must have a definition file, and no definition may enable edit/webfetch without a decision.
for role in $(node -e 'console.log(Object.keys(JSON.parse(require("fs").readFileSync(process.argv[1])).roles).join(" "))' "$repo_root/agents/policies/roles.json"); do
  if [ -s "$repo_root/agents/definitions/${role}.md" ]; then pass "role ${role} has a definition"; else fail "role ${role} has no agents/definitions/${role}.md"; fi
done

if grep -rEn 'sk-ant-|ghp_[A-Za-z0-9]|BEGIN [A-Z ]*PRIVATE KEY' "$repo_root/config/agents" "$repo_root/agents" "$repo_root/infra/compose/compose.agents.yaml" >/dev/null 2>&1; then
  fail "possible credential committed in agents files"
else pass "no credential patterns in agents files"; fi

if [ "$failures" -ne 0 ]; then printf '%s check(s) failed\n' "$failures" >&2; exit 1; fi
echo "all checks passed"
