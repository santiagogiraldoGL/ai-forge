#!/usr/bin/env bash
# Offline test of the Claude run API wrapper: no containers, no network, no model calls.
# It runs claude-api-server.mjs on a loopback port with a fake `claude` binary and checks auth,
# validation, workspace isolation, the policy-derived CLI arguments and the child environment.
set -uo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
command -v node >/dev/null 2>&1 || { echo "FAIL  node not installed" >&2; exit 1; }

scratch="$(mktemp -d)"
server_pid=""
cleanup() { [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null; rm -rf "$scratch"; }
trap cleanup EXIT

mkdir -p "$scratch/workspaces" "$scratch/projects"
cat > "$scratch/fake-claude" <<'FAKE'
#!/usr/bin/env bash
# Echo how we were called as the JSON a real `claude -p --output-format json` would return.
prompt="$(cat)"
node -e '
const [prompt, ...args] = process.argv.slice(1);
console.log(JSON.stringify({ type: "result", result: "ok", prompt, args,
  cwd: process.cwd(), has_api_key: Boolean(process.env.ANTHROPIC_API_KEY),
  has_api_token: Boolean(process.env.FORGE_CLAUDE_API_TOKEN), run_id: process.env.FORGE_RUN_ID }));
' "$prompt" "$@"
FAKE
chmod +x "$scratch/fake-claude"

port=$((20000 + RANDOM % 20000))
FORGE_CLAUDE_API_TOKEN=selftest-token ANTHROPIC_API_KEY=dummy-model-key PORT="$port" \
CLAUDE_BIN="$scratch/fake-claude" FORGE_POLICY_DIR="$repo_root/agents/policies" \
FORGE_DEFINITIONS_DIR="$repo_root/agents/definitions" FORGE_WORKSPACES_DIR="$scratch/workspaces" \
FORGE_PROJECTS_DIR="$scratch/projects" \
  node "$repo_root/config/agents/runtime/claude-api-server.mjs" > "$scratch/server.log" 2>&1 &
server_pid=$!

for _ in $(seq 1 50); do
  node -e "fetch('http://127.0.0.1:$port/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" && break
  sleep 0.1
done

exec node --input-type=module - "$port" "$scratch" "$repo_root" <<'JS'
import { readdirSync } from 'node:fs';
const [port, scratch] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
let failures = 0;
const check = (ok, name) => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}`); if (!ok) failures += 1; };
const call = async (body, token = 'selftest-token') => {
  const response = await fetch(`${base}/v1/runs`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
};

const health = await fetch(`${base}/healthz`).then((r) => r.json()).catch(() => null);
check(health?.status === 'ok', 'healthz answers ok without credentials (server is up)');
check(JSON.stringify(health).includes('dummy-model-key') === false, 'healthz does not leak secrets');

check((await call({}, null)).status === 401, 'missing token is rejected with 401');
check((await call({}, 'wrong-token')).status === 401, 'wrong token is rejected with 401');
check((await call({ run_id: 'run-abcdef01', role: 'root', prompt: 'x' })).status === 400, 'unknown role is rejected');
check((await call({ run_id: '../escape', role: 'reviewer', prompt: 'x' })).status === 400, 'path-traversal run_id is rejected');
check((await call({ run_id: 'run-abcdef02', role: 'reviewer', prompt: 'x', project: '../etc' })).status === 400, 'path-traversal project is rejected');
check((await call({ run_id: 'run-abcdef03', role: 'reviewer', prompt: '' })).status === 400, 'empty prompt is rejected');

const ok = await call({ run_id: 'run-abcdef10', role: 'reviewer', prompt: 'Review the change', max_turns: 9999 });
check(ok.status === 200 && ok.body?.exit_code === 0, 'valid run returns 200 with exit_code 0');
const result = ok.body?.result ?? {};
const args = result.args ?? [];
const arg = (flag) => args[args.indexOf(flag) + 1];
check(result.prompt === 'Review the change', 'prompt is passed on stdin, not argv');
check(arg('--permission-mode') === 'dontAsk', 'permission mode is dontAsk (default deny)');
check(arg('--max-turns') === '25', 'caller cannot raise max_turns above the role cap (25)');
check(arg('--max-budget-usd') === '3', 'budget cap comes from the role policy');
check(!arg('--allowedTools')?.includes('Edit') && arg('--allowedTools')?.includes('Read'), 'reviewer is read-only (no Edit/Write)');
check(arg('--setting-sources') === 'user', 'repository settings are not loaded');
check(args.includes('--no-session-persistence') && args.includes('--strict-mcp-config'), 'no session persistence and strict MCP config');
check((arg('--append-system-prompt') ?? '').startsWith('You are the Forge reviewer') && !(arg('--append-system-prompt') ?? '').includes('---'), 'system prompt is the definition body without frontmatter');
check(result.has_api_key === true && result.has_api_token === false, 'child gets the model key but not the API bearer token');
check(result.cwd?.endsWith('run-abcdef10') && result.run_id === 'run-abcdef10', 'run executes inside its own workspace');
check(readdirSync(`${scratch}/workspaces`).length === 0, 'workspace is removed after the run');

const lowered = await call({ run_id: 'run-abcdef11', role: 'reviewer', prompt: 'x', max_turns: 3 });
check(lowered.body?.result?.args?.[lowered.body.result.args.indexOf('--max-turns') + 1] === '3', 'caller can lower max_turns');

const missingProject = await call({ run_id: 'run-abcdef12', role: 'reviewer', prompt: 'x', project: 'does-not-exist' });
check(missingProject.status === 422, 'cloning a missing project fails with 422 and no run');
check(readdirSync(`${scratch}/workspaces`).length === 0, 'workspace is removed after a failed clone');

process.exit(failures === 0 ? 0 : 1);
JS
