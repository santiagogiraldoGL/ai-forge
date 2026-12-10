// Forge Claude headless run API (W01-C). Zero dependencies, Node 22.
//
// POST /v1/runs   (Authorization: Bearer <token>)  runs one `claude -p` job in a fresh workspace.
// GET  /healthz   unauthenticated liveness; contains no secrets.
//
// Safety properties: bearer auth with constant-time compare, strict input validation, a role
// allowlist from the mounted policy file, one workspace per run ID (never reused), a bounded
// number of concurrent runs, a wall-clock timeout, an output size cap, no shell (argument
// arrays only) and a minimal environment for the child process (the API token is not passed on).
import { createServer } from 'node:http';
import { spawn } from 'node:child_process';
import { readFileSync, mkdirSync, rmSync, existsSync } from 'node:fs';
import { timingSafeEqual, createHash } from 'node:crypto';
import path from 'node:path';

const config = {
  port: Number(process.env.PORT || 8090),
  token: process.env.FORGE_CLAUDE_API_TOKEN || '',
  claudeBin: process.env.CLAUDE_BIN || 'claude',
  policyDir: process.env.FORGE_POLICY_DIR || '/etc/forge-agents/policies',
  definitionsDir: process.env.FORGE_DEFINITIONS_DIR || '/etc/forge-agents/definitions',
  workspacesDir: process.env.FORGE_WORKSPACES_DIR || '/workspaces',
  projectsDir: process.env.FORGE_PROJECTS_DIR || '/projects',
  giteaUrl: (process.env.FORGE_GITEA_INTERNAL_URL || 'http://gitea:3000').replace(/\/+$/, ''),
  maxConcurrentRuns: Number(process.env.FORGE_MAX_CONCURRENT_RUNS || 2),
  maxBodyBytes: 256 * 1024,
  maxOutputBytes: 5 * 1024 * 1024,
  removeWorkspace: process.env.FORGE_KEEP_WORKSPACES !== 'true',
};

const RUN_ID_PATTERN = /^[a-z0-9][a-z0-9-]{7,63}$/;
const PROJECT_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$/;
const REMOTE_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._-]{0,99}\/[A-Za-z0-9][A-Za-z0-9._-]{0,99}$/;
const MAX_PROMPT_CHARACTERS = 100_000;

let activeRuns = 0;

function log(event, fields = {}) {
  // Never log prompts, tokens or model output.
  process.stdout.write(JSON.stringify({ ts: new Date().toISOString(), service: 'claude-api', event, ...fields }) + '\n');
}

function loadPolicy() {
  const policy = JSON.parse(readFileSync(path.join(config.policyDir, 'roles.json'), 'utf8'));
  if (!policy || typeof policy.roles !== 'object') throw new Error('roles.json has no roles');
  return policy;
}

function stripFrontmatter(markdown) {
  return markdown.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '').trim();
}

function tokenMatches(presented) {
  if (!config.token) return false; // fail closed when no token is configured
  const digest = (value) => createHash('sha256').update(value).digest();
  return timingSafeEqual(digest(presented), digest(config.token));
}

function sendJson(response, status, body) {
  const payload = JSON.stringify(body);
  response.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(payload) });
  response.end(payload);
}

function readJsonBody(request) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    request.on('data', (chunk) => {
      size += chunk.length;
      if (size > config.maxBodyBytes) {
        reject(Object.assign(new Error('request body too large'), { status: 413 }));
        request.destroy();
        return;
      }
      chunks.push(chunk);
    });
    request.on('end', () => {
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      } catch {
        reject(Object.assign(new Error('body must be valid JSON'), { status: 400 }));
      }
    });
    request.on('error', reject);
  });
}

// Returns the validated run description or throws an error carrying an HTTP status.
export function validateRunRequest(body, policy) {
  const invalid = (message) => Object.assign(new Error(message), { status: 400 });
  if (!body || typeof body !== 'object' || Array.isArray(body)) throw invalid('body must be a JSON object');
  const { run_id: runId, role, prompt, project, remote, max_turns: requestedTurns } = body;
  if (typeof runId !== 'string' || !RUN_ID_PATTERN.test(runId)) throw invalid('run_id must match ' + RUN_ID_PATTERN);
  if (typeof role !== 'string' || !Object.hasOwn(policy.roles, role)) throw invalid('unknown role');
  if (typeof prompt !== 'string' || prompt.length === 0 || prompt.length > MAX_PROMPT_CHARACTERS) throw invalid('prompt must be a non-empty string up to ' + MAX_PROMPT_CHARACTERS + ' characters');
  if (project !== undefined && (typeof project !== 'string' || !PROJECT_PATTERN.test(project))) throw invalid('project must be a plain directory name under the projects volume');
  if (remote !== undefined && (typeof remote !== 'string' || !REMOTE_PATTERN.test(remote))) throw invalid('remote must look like owner/repo');
  const roleLimits = policy.roles[role];
  let maxTurns = roleLimits.max_turns;
  if (requestedTurns !== undefined) {
    if (!Number.isInteger(requestedTurns) || requestedTurns < 1) throw invalid('max_turns must be a positive integer');
    maxTurns = Math.min(requestedTurns, roleLimits.max_turns); // callers can only lower the budget
  }
  return { runId, role, prompt, project, remote, maxTurns };
}

export function buildClaudeArguments(roleLimits, systemPrompt, maxTurns, settingsPath) {
  const args = [
    '-p',
    '--output-format', 'json',
    '--permission-mode', 'dontAsk', // anything not explicitly allowed is denied; never prompts
    '--settings', settingsPath,
    '--setting-sources', 'user', // never load settings from the (untrusted) cloned repository
    '--strict-mcp-config', // MCP servers only from an explicit --mcp-config (none here)
    '--no-session-persistence',
    '--max-turns', String(maxTurns),
    '--max-budget-usd', String(roleLimits.max_budget_usd),
    '--allowedTools', roleLimits.allowed_tools.join(','),
  ];
  if (systemPrompt) args.push('--append-system-prompt', systemPrompt);
  return args;
}

function runProcess(command, args, options) {
  return new Promise((resolve) => {
    const child = spawn(command, args, { ...options, shell: false, detached: true, stdio: ['pipe', 'pipe', 'pipe'] });
    let stdout = '';
    let stderr = '';
    let truncated = false;
    let timedOut = false;
    const timer = options.timeoutMs && setTimeout(() => {
      timedOut = true;
      try { process.kill(-child.pid, 'SIGKILL'); } catch { /* already gone */ }
    }, options.timeoutMs);
    const collect = (current, chunk) => {
      if (current.length + chunk.length > config.maxOutputBytes) { truncated = true; return current; }
      return current + chunk;
    };
    child.stdout.on('data', (chunk) => { stdout = collect(stdout, chunk.toString('utf8')); });
    child.stderr.on('data', (chunk) => { stderr = collect(stderr, chunk.toString('utf8')); });
    child.on('error', (error) => { clearTimeout(timer); resolve({ code: 127, stdout, stderr: String(error.message), timedOut, truncated }); });
    child.on('close', (code) => { clearTimeout(timer); resolve({ code, stdout, stderr, timedOut, truncated }); });
    child.stdin.on('error', () => {});
    child.stdin.end(options.input || '');
  });
}

async function executeRun(run, policy) {
  const roleLimits = policy.roles[run.role];
  const workspace = path.join(config.workspacesDir, run.runId);
  if (existsSync(workspace)) throw Object.assign(new Error('workspace for this run_id already exists'), { status: 409 });
  mkdirSync(workspace, { mode: 0o700 });
  const startedAt = Date.now();
  try {
    let workingDirectory = workspace;
    if (run.project) {
      const source = path.join(config.projectsDir, run.project);
      const checkout = path.join(workspace, 'repo');
      const clone = await runProcess('git', ['clone', '--quiet', '--no-hardlinks', '--', source, checkout], { cwd: workspace, env: process.env, timeoutMs: 120_000 });
      if (clone.code !== 0) throw Object.assign(new Error('could not clone project into the run workspace'), { status: 422 });
      if (run.remote) {
        await runProcess('git', ['remote', 'set-url', 'origin', `${config.giteaUrl}/${run.remote}.git`], { cwd: checkout, env: process.env, timeoutMs: 10_000 });
      }
      workingDirectory = checkout;
    }
    const definitionFile = path.join(config.definitionsDir, `${roleLimits.definition || run.role}.md`);
    const systemPrompt = existsSync(definitionFile) ? stripFrontmatter(readFileSync(definitionFile, 'utf8')) : '';
    const args = buildClaudeArguments(roleLimits, systemPrompt, run.maxTurns, path.join(config.policyDir, 'claude-settings.json'));
    const childEnvironment = {
      PATH: process.env.PATH, HOME: process.env.HOME, LANG: 'C.UTF-8',
      ANTHROPIC_API_KEY: process.env.ANTHROPIC_API_KEY,
      DISABLE_AUTOUPDATER: '1',
      FORGE_RUN_ID: run.runId, FORGE_ROLE: run.role,
    };
    for (const [key, value] of Object.entries(process.env)) {
      if (key.startsWith('GIT_CONFIG_') || key === 'GIT_TERMINAL_PROMPT') childEnvironment[key] = value;
    }
    const outcome = await runProcess(config.claudeBin, args, {
      cwd: workingDirectory, env: childEnvironment, input: run.prompt, timeoutMs: roleLimits.timeout_seconds * 1000,
    });
    let result = null;
    try { result = JSON.parse(outcome.stdout); } catch { /* non-JSON output is reported as raw */ }
    return {
      run_id: run.runId, role: run.role, exit_code: outcome.code, timed_out: outcome.timedOut,
      output_truncated: outcome.truncated, duration_ms: Date.now() - startedAt,
      result, raw_output: result === null ? outcome.stdout : undefined,
      error_output: outcome.code === 0 ? undefined : outcome.stderr.slice(-4000),
    };
  } finally {
    if (config.removeWorkspace) rmSync(workspace, { recursive: true, force: true });
  }
}

// Model access is either an API key (secret file) or an OAuth login done inside the container with
// `claude auth login`, which writes $HOME/.claude/.credentials.json. The login happens while the
// server runs, so the file is checked on every call instead of once at start. Only its existence is
// checked here; its content is never read or logged.
function modelConfigured() {
  if (process.env.ANTHROPIC_API_KEY) return true;
  return Boolean(process.env.HOME) && existsSync(path.join(process.env.HOME, '.claude', '.credentials.json'));
}

async function handleRun(request, response, policy) {
  const presented = (request.headers.authorization || '').replace(/^Bearer\s+/i, '');
  if (!tokenMatches(presented)) {
    log('auth_failed');
    return sendJson(response, 401, { error: 'unauthorized' });
  }
  if (!modelConfigured()) return sendJson(response, 503, { error: 'model credentials are not configured' });
  let run;
  try {
    run = validateRunRequest(await readJsonBody(request), policy);
  } catch (error) {
    return sendJson(response, error.status || 400, { error: error.message });
  }
  if (activeRuns >= config.maxConcurrentRuns) {
    response.setHeader('retry-after', '30');
    return sendJson(response, 429, { error: 'too many concurrent runs' });
  }
  activeRuns += 1;
  log('run_started', { run_id: run.runId, role: run.role });
  try {
    const report = await executeRun(run, policy);
    log('run_finished', { run_id: run.runId, role: run.role, exit_code: report.exit_code, timed_out: report.timed_out, duration_ms: report.duration_ms });
    sendJson(response, 200, report);
  } catch (error) {
    log('run_rejected', { run_id: run.runId, status: error.status || 500 });
    sendJson(response, error.status || 500, { error: error.status ? error.message : 'internal error' });
  } finally {
    activeRuns -= 1;
  }
}

export function createApiServer(policy) {
  return createServer((request, response) => {
    const { pathname } = new URL(request.url, 'http://localhost');
    if (request.method === 'GET' && pathname === '/healthz') {
      return sendJson(response, 200, {
        status: 'ok', active_runs: activeRuns, max_concurrent_runs: config.maxConcurrentRuns,
        llm_configured: modelConfigured(),
      });
    }
    if (request.method === 'POST' && pathname === '/v1/runs') {
      return handleRun(request, response, policy).catch(() => sendJson(response, 500, { error: 'internal error' }));
    }
    return sendJson(response, 404, { error: 'not found' });
  });
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const policy = loadPolicy();
  if (!config.token) { console.error('fatal: FORGE_CLAUDE_API_TOKEN is not set'); process.exit(78); }
  createApiServer(policy).listen(config.port, '0.0.0.0', () => log('listening', { port: config.port }));
}
