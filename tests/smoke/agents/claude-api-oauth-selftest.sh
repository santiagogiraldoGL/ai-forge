#!/usr/bin/env bash
# Offline test: claude-api accepts an OAuth login (`claude auth login`) as model credentials when no
# ANTHROPIC_API_KEY is set. No containers, no network, no model calls: a fake `claude` binary stands in.
# The login happens AFTER the server started (docker exec ... claude auth login), so the credentials
# file must be noticed without a restart.
set -uo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
command -v node >/dev/null 2>&1 || { echo "FAIL  node not installed" >&2; exit 1; }

scratch="$(mktemp -d)"
server_pid=""
cleanup() { [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null; rm -rf "$scratch"; }
trap cleanup EXIT

mkdir -p "$scratch/workspaces" "$scratch/projects" "$scratch/home"
cat > "$scratch/fake-claude" <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
node -e 'console.log(JSON.stringify({ type: "result", result: "ok", home: process.env.HOME, has_api_key: Boolean(process.env.ANTHROPIC_API_KEY) }))'
FAKE
chmod +x "$scratch/fake-claude"

port=$((20000 + RANDOM % 20000))
env -u ANTHROPIC_API_KEY HOME="$scratch/home" \
FORGE_CLAUDE_API_TOKEN=selftest-token PORT="$port" \
CLAUDE_BIN="$scratch/fake-claude" FORGE_POLICY_DIR="$repo_root/agents/policies" \
FORGE_DEFINITIONS_DIR="$repo_root/agents/definitions" FORGE_WORKSPACES_DIR="$scratch/workspaces" \
FORGE_PROJECTS_DIR="$scratch/projects" \
  node "$repo_root/config/agents/runtime/claude-api-server.mjs" > "$scratch/server.log" 2>&1 &
server_pid=$!

for _ in $(seq 1 50); do
  node -e "fetch('http://127.0.0.1:$port/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" && break
  sleep 0.1
done

exec node --input-type=module - "$port" "$scratch" <<'JS'
import { mkdirSync, writeFileSync, rmSync } from 'node:fs';
const [port, scratch] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
let failures = 0;
const check = (ok, name) => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}`); if (!ok) failures += 1; };
const health = () => fetch(`${base}/healthz`).then((r) => r.json());
const run = (id) => fetch(`${base}/v1/runs`, {
  method: 'POST',
  headers: { 'content-type': 'application/json', authorization: 'Bearer selftest-token' },
  body: JSON.stringify({ run_id: id, role: 'reviewer', prompt: 'Review the change' }),
}).then(async (r) => ({ status: r.status, body: await r.json().catch(() => null) }));

check((await health()).llm_configured === false, 'no API key and no login: llm_configured is false');
check((await run('run-oauth001')).status === 503, 'no API key and no login: a run is refused with 503');

// `claude auth login` writes this file into $HOME/.claude while the server keeps running.
mkdirSync(`${scratch}/home/.claude`, { recursive: true });
writeFileSync(`${scratch}/home/.claude/.credentials.json`, '{}');

const afterLogin = await health();
check(afterLogin.llm_configured === true, 'after login (no restart): llm_configured is true');
check(!JSON.stringify(afterLogin).includes('credentials'), 'healthz does not reveal where the credentials are');
const accepted = await run('run-oauth002');
check(accepted.status === 200 && accepted.body?.exit_code === 0, 'after login: a run is accepted');
check(accepted.body?.result?.home === `${scratch}/home` && accepted.body?.result?.has_api_key === false,
  'the child runs with the same HOME (so it finds the login) and no API key');

rmSync(`${scratch}/home/.claude/.credentials.json`);
check((await health()).llm_configured === false, 'after logout: llm_configured is false again');

process.exit(failures === 0 ? 0 : 1);
JS
