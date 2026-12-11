#!/usr/bin/env bash
# Static checks of the OpenChamber module: overlay, OpenCode config, Traefik route, Authelia rule.
# Needs docker (compose CLI) and node but starts nothing. Dummy values are supplied for variables
# other modules require.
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
pass "all overlays render together"

printf '%s' "$rendered" | REPO_ROOT="$repo_root" node -e '
const compose = JSON.parse(require("fs").readFileSync(0));
let failures = 0;
const check = (ok, name) => { console.log(`${ok ? "PASS" : "FAIL"}  ${name}`); if (!ok) failures += 1; };
const service = compose.services["openchamber"];
if (!service) { check(false, "openchamber is defined"); process.exit(1); }
const volumes = service.volumes || [];
check(!volumes.some((v) => String(v.source).includes("docker.sock")), "openchamber does not mount the Docker socket");
check(!(service.ports && service.ports.length), "openchamber publishes no ports");
check(Object.keys(service.networks || {}).join() === "exec", "openchamber is on the exec network only");
check(/^ghcr\.io\/openchamber\/openchamber:[0-9]+\.[0-9]+\.[0-9]+$/.test(service.image), `openchamber image tag is a pinned version (${service.image})`);
check(String(service.user) === "1000:1000", "openchamber runs as the image user 1000:1000");
check(JSON.stringify(service.cap_drop) === JSON.stringify(["ALL"]) && service.privileged !== true, "openchamber drops all capabilities and is not privileged");
check((service.security_opt || []).includes("no-new-privileges:true"), "openchamber sets no-new-privileges");
check(Boolean(service.mem_limit) && Boolean(service.pids_limit), "openchamber has memory and pids limits");
check(Boolean(service.healthcheck), "openchamber has a healthcheck");
check(!Object.values(service.environment || {}).some((v) => /sk-ant|ghp_|token=/i.test(String(v))), "no plaintext credentials in the environment");
check(!Object.keys(service.environment || {}).some((k) => /PASSWORD|TOKEN|KEY/i.test(k)), "the UI password is not an environment variable (it is a secret file)");
check((service.secrets || []).some((s) => s.source === "openchamber_ui_password"), "openchamber mounts the openchamber_ui_password secret");
const bind = (target) => volumes.find((v) => v.target === target);
const claude = bind("/home/openchamber/.claude");
check(Boolean(claude) && claude.type === "bind" && claude.read_only !== true && /\/\.runtime\/openchamber\/claude$/.test(claude.source),
  "the Claude login lives in a writable bind mount under .runtime/openchamber/claude");
const opencodeConfig = bind("/home/openchamber/.config/opencode");
check(Boolean(opencodeConfig) && /\/\.runtime\/openchamber\/opencode-config$/.test(opencodeConfig.source), "OpenCode config dir is a bind mount under .runtime/openchamber");
const cache = bind("/home/openchamber/.cache/opencode");
check(Boolean(cache) && /\/\.runtime\/openchamber\/cache$/.test(cache.source), "the plugin download cache persists in .runtime/openchamber/cache (no re-download on recreate)");
const pluginFile = bind("/home/openchamber/.config/opencode/opencode.json");
check(Boolean(pluginFile) && pluginFile.read_only === true && /\/config\/openchamber\/opencode\.json$/.test(pluginFile.source), "opencode.json comes from the repo, read-only");
check(volumes.every((v) => String(v.source).startsWith(process.env.REPO_ROOT + "/")), "every mount source is inside the repo (no host user profile)");
process.exit(failures ? 1 : 0);
' || failures=$((failures + 1))

config="$repo_root/config/openchamber/opencode.json"
if node -e '
const c = JSON.parse(require("fs").readFileSync(process.argv[1]));
const plugins = c.plugins || [];
process.exit(plugins.length === 1 && /^opencode-claude-auth@[0-9]+\.[0-9]+\.[0-9]+$/.test(plugins[0]) ? 0 : 1);
' "$config" 2>/dev/null; then pass "opencode.json loads exactly one plugin, opencode-claude-auth, pinned to an exact version"
else fail "config/openchamber/opencode.json must list only opencode-claude-auth@<exact version> under plugins"; fi

# Only Anthropic (through the plugin) is offered. OpenCode Zen (pay-per-use, free models, sends prompts
# to opencode.ai) and the built-in claude-agent provider (needs a `claude` CLI this image does not have)
# are off, by allowlist and explicitly.
if node -e '
const c = JSON.parse(require("fs").readFileSync(process.argv[1]));
const enabled = c.enabled_providers || [];
const disabled = c.disabled_providers || [];
process.exit(enabled.length === 1 && enabled[0] === "anthropic" && disabled.includes("opencode") && disabled.includes("claude-agent") ? 0 : 1);
' "$config" 2>/dev/null; then pass "opencode.json allows only the anthropic provider and disables opencode (Zen) and claude-agent"
else fail "opencode.json must set enabled_providers to [anthropic] and disabled_providers to include opencode and claude-agent"; fi

# No update checks, no remote model list, no free Zen models, no push relay.
compose_file="$repo_root/infra/compose/compose.openchamber.yaml"
for flag in OPENCODE_DISABLE_AUTOUPDATE OPENCODE_DISABLE_MODELS_FETCH OPENCODE_DISABLE_FREE_MODELS OPENCHAMBER_PUSH_RELAY_DISABLED; do
  if grep -Eq "^ +${flag}: *\"?1\"?$" "$compose_file"; then pass "${flag}=1 is set on openchamber"
  else fail "compose.openchamber.yaml must set ${flag}: \"1\""; fi
done

route="$repo_root/config/identity/traefik/dynamic/90-openchamber.yaml"
# Decision: OpenChamber is protected by its own UI password only; Authelia is not in front of it.
if [ -f "$route" ] && grep -q 'Host(`openchamber.forge.localhost`)' "$route" && grep -q 'http://openchamber:3000' "$route" \
  && grep -q 'security-headers' "$route" && ! grep -v '^ *#' "$route" | grep -q 'authelia'; then
  pass "Traefik routes openchamber.forge.localhost to openchamber:3000 without Authelia (the UI password is the gate)"
else fail "90-openchamber.yaml must route Host(openchamber.forge.localhost) to http://openchamber:3000 with security-headers and no authelia middleware"; fi

authelia="$repo_root/config/identity/authelia/configuration.yml"
if ! grep -q "openchamber" "$authelia"; then
  pass "Authelia has no rule for openchamber.forge.localhost"
else fail "openchamber must not be listed in the Authelia access rules"; fi

[ -s "$repo_root/config/openchamber/README.md" ] && pass "config/openchamber/README.md exists" || fail "config/openchamber/README.md is missing"

if grep -rEn 'sk-ant-|ghp_[A-Za-z0-9]|BEGIN [A-Z ]*PRIVATE KEY' "$repo_root/config/openchamber" "$repo_root/infra/compose/compose.openchamber.yaml" >/dev/null 2>&1; then
  fail "possible credential committed in openchamber files"
else pass "no credential patterns in openchamber files"; fi

if [ "$failures" -ne 0 ]; then printf '%s check(s) failed\n' "$failures" >&2; exit 1; fi
echo "all checks passed"
