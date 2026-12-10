# Agents (OpenCode + Claude headless) - W01-C

Overlay: `infra/compose/compose.agents.yaml`. Definitions: `agents/definitions/`. Policies: `agents/policies/`. Smoke tests: `tests/smoke/agents/`.

## What runs

| Service | Image (built locally, pinned) | Port (exec network only) | Purpose |
|---|---|---|---|
| `opencode-api` | `ai-forge/opencode-agent:1.19.6` (npm `opencode-ai@1.19.6` on `node:22.12.0-bookworm-slim`) | 4096 | `opencode serve`, HTTP API with basic auth. Health: `GET /global/health` (authenticated). |
| `claude-api` | `ai-forge/claude-agent:2.1.337` (npm `@anthropic-ai/claude-code@2.1.337`) | 8090 | Run API in `config/agents/runtime/claude-api-server.mjs` around `claude -p`. `GET /healthz` (open, no secrets), `POST /v1/runs` (bearer token). |

Both are built from `config/agents/runtime/Dockerfile` (targets `opencode`, `claude`) by `docker compose build`/`up`.

## Isolation model

- **No Docker socket, no published ports, `exec` network only.** Gitea and `gitea-mcp` are also on `exec`, so agents can clone/push and call MCP without reaching Postgres or other `app` services. `claude-api` is routed at `https://agents.forge.localhost` (only `/v1/` and `/healthz`, `config/identity/traefik/dynamic/50-agents.yaml`) without forwardAuth, because it enforces its own bearer token; Traefik therefore also joins `exec`. `opencode-api` stays internal. The Wave 03 dispatcher can use either path.
- **Per-run workspaces.** Each run uses `/workspaces/<run_id>` on a tmpfs (`FORGE_AGENT_WORKSPACE_SIZE`, default 1g, counted against the memory limit). `claude-api` creates it with mode 0700, refuses to reuse a run ID (409), clones the project into it, and deletes it afterwards (`FORGE_KEEP_WORKSPACES=true` keeps it for debugging). Durable output leaves only through `git push` to Gitea.
- **Shared projects are read-only.** The `ai-forge-projects` volume is mounted read-only at `/projects` and is only a clone source (`project` field of a run). Agents never write to it.
- **Bounded.** Per container: `FORGE_AGENT_MEMORY_LIMIT` (3g), `FORGE_AGENT_CPUS` (2.0), 512 pids, `FORGE_AGENT_MAX_CONCURRENT_RUNS` (2, then HTTP 429). Per run (from `agents/policies/roles.json`): max turns, wall-clock timeout (SIGKILL of the process group), budget cap in USD, 5 MB output cap.
- **Unprivileged.** uid 10001, read-only root filesystem, all capabilities dropped, `no-new-privileges`, no sudo, no Docker CLI in the image.
- **Default-deny tool policy.** See `agents/policies/README.md`. Claude runs with `--permission-mode dontAsk`, `--setting-sources user` and `--strict-mcp-config`, and the deny rules are also mounted as managed settings so a `.claude/settings.json` in a cloned (untrusted) repository cannot loosen them. OpenCode denies bash by default, denies webfetch/websearch/external directories, and denies reading `.env`/key files.
- **Secrets** are Docker secrets read by the entrypoint and exported only to the one process that needs them; `claude-api` does not pass its own bearer token to `claude`. Run prompts and model output are never logged (JSON log lines carry only run ID, role, exit code, duration), so Alloy/Loki can correlate runs by `run_id`.

## Run API (`claude-api`)

```http
POST /v1/runs        Authorization: Bearer <claude_api_token>
{ "run_id": "run-8f3a2c1d", "role": "implementer", "prompt": "...",
  "project": "my-repo",            // optional: directory under /projects to clone
  "remote": "owner/repo",           // optional: origin is set to ${FORGE_GITEA_INTERNAL_URL}/owner/repo.git
  "max_turns": 20 }                 // optional: can only lower the role cap
```

The response is synchronous JSON: `exit_code`, `timed_out`, `duration_ms`, and `result` (Claude's `--output-format json` result). Roles come from `agents/policies/roles.json`; each role's system prompt is the body of `agents/definitions/<role>.md`. Error codes: 400 invalid input, 401 bad token, 409 run ID reuse, 422 project clone failed, 429 busy, 503 no model key.

## OpenCode

Config lives in `config/agents/opencode/opencode.json` (mounted as `/etc/forge-agents/opencode/opencode.json`, selected with `OPENCODE_CONFIG_DIR`). The definitions in `agents/definitions/*.md` are mounted as OpenCode agents (`.../agents/`), so `implementer`, `reviewer` and `planner` exist in both runtimes. Use HTTP basic auth, user `forge`, password from the `opencode_server_password` secret. Config keys were verified by running `opencode debug config` / `debug agent` against 1.19.6 (the online docs describe a newer `permissions`/`agents` schema; 1.19.6 uses the `permission`/`agent` keys used here).

## Bootstrap

```bash
config/agents/scripts/generate-secrets.sh        # creates .runtime/secrets/agents/* (Git-ignored)
export ANTHROPIC_API_KEY=...                     # optional, read once by the script above
docker compose -f infra/compose/compose.yaml ... -f infra/compose/compose.agents.yaml up -d --build
tests/smoke/agents/agents-health.sh && tests/smoke/agents/isolation.sh
```

## OAuth login instead of an API key (`claude-api`)

`claude-api` accepts either the `anthropic_api_key` secret or an OAuth login done inside the container. The container is Linux, so it cannot reuse the host's login (on macOS Claude Code keeps it in the Keychain, not in `~/.claude*`); the host profile directory is deliberately **not** mounted, because it also holds session history, project memory, hooks and plugins that agent runs must not see. Log in once instead:

```bash
just login            # claude auth login in the container: open the printed URL, paste the code back
just login status     # sign-in state plus the API's llm_configured (no restart needed after login)
just login logout     # sign out
```

`just login` needs a real terminal and a running `claude-api` that has the login mount (run `just up` first; it tells you if not). Inside Claude Code, type `! just login`. It wraps `docker exec -it <claude-api> claude auth login` (`scripts/login.sh`).

- The login lands in `.runtime/agents/claude-auth/` (bind-mounted at `/home/agent/.claude`, git-ignored, created by `generate-secrets.sh`), so it survives restarts. Revoke with `just login logout` or by emptying that directory.
- `llm_configured` and the 503 check look for `.credentials.json` on every call; the file's content is never read or logged. An API key, when set, still takes precedence.
- The credential is readable by the agent process by design (same limit as the API key, see below). Use an account whose terms allow automated, headless use; a long-lived API key under your own control is the stricter alternative.
- Anything placed in that directory becomes user-level Claude settings (`--setting-sources user`), so keep it for the login only.
- Unverified: the interactive login flow inside the container (printed URL, pasted code) and a first real model call.

## Required environment variables

All have defaults; none carries a secret. Secrets are files, not variables.

| Variable | Default | Notes |
|---|---|---|
| `FORGE_GITEA_INTERNAL_URL` | `http://gitea:3000` | Gitea base URL on `exec`; the git credential helper only answers for this host. |
| `FORGE_AGENT_MEMORY_LIMIT` | `3g` | Per agent container. |
| `FORGE_AGENT_CPUS` | `2.0` | Per agent container. |
| `FORGE_AGENT_WORKSPACE_SIZE` | `1g` | tmpfs size for `/workspaces`; raise for large repositories (and the memory limit with it). |
| `FORGE_AGENT_MAX_CONCURRENT_RUNS` | `2` | Concurrent `claude` runs in `claude-api`. |

Secret files in `.runtime/secrets/agents/` (create with the script above):

| File | Source | Used by |
|---|---|---|
| `opencode_server_password` | generated | `opencode-api` basic auth |
| `claude_api_token` | generated | `claude-api` bearer token (the dispatcher needs a copy) |
| `anthropic_api_key` | operator (`ANTHROPIC_API_KEY`) | model access in both services; empty = no model calls (`claude-api` returns 503) |
| `gitea_worker_token` | `scripts/seed.sh services` (token of Gitea user `forge-worker`; the agent containers are restarted to load it) | scoped Gitea token for pushing `work/*` branches; empty = no push |

Secret files are 0644 inside a 0700 directory so the unprivileged container user can read the bind mount on Linux.

## Verification notes and known limits

- Not run (no containers by instruction): image builds (`docker buildx build --check` passes), container health, the tests `agents-health.sh` and `isolation.sh`. The wrapper is covered offline by `claude-api-selftest.sh` using a fake `claude`.
- Unverified: the `claude` CLI flags were taken from the Claude Code docs, not from running 2.1.337 (the sandbox denied running the package's install script). In particular `--setting-sources user`, `--max-budget-usd` and `/etc/claude-code/managed-settings.json` should be confirmed on first real run.
- Deny rules are string patterns and are best-effort; they are not a substitute for the container boundary. A model that can run `node`/`python3`/`npm run` can still read the mounted worker token and egress to the internet. Egress allowlisting on `exec` and a dedicated Gitea token per run are Wave 04 hardening items.
- `exec` is not an internal network, so agents can reach model providers (required) and the internet.
- The Anthropic key and Gitea worker token are readable by the agent process by design; keep the Gitea token scoped to push `work/*` branches and comment.
- Runs are synchronous HTTP; a restart loses in-flight runs. The Forge run state machine (Wave 03) owns retries and persistence.
