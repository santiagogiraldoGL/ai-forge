# OpenChamber

Overlay: `infra/compose/compose.openchamber.yaml`. Route: `config/identity/traefik/dynamic/90-openchamber.yaml`. Smoke test: `tests/smoke/openchamber/static.sh`.

## What it is

[OpenChamber](https://github.com/openchamber/openchamber) (MIT) is a web UI for the OpenCode coding agent. The image `ghcr.io/openchamber/openchamber:2.9.1` bundles OpenCode (2.4.6 packages), so this module does not use `opencode-api` from the agents module; the two are independent. Automation keeps using `claude-api` (the headless Claude Code CLI); OpenChamber is for people.

URL: `https://openchamber.forge.localhost:8443`. By decision there is **no Authelia** in front of it: the UI's own password is the only gate. The password is a fixed demo login, like the other demo logins: `openchamber` (seeded by `config/openchamber/scripts/generate-secrets.sh`, run by `just sandbox`). Set `FORGE_OPENCHAMBER_UI_PASSWORD` to use another one; the seed enforces the value on every run, and when it changes an existing one it tells you to restart (`docker compose restart openchamber`). Anyone who knows the password can run model-driven tools with the Claude login, so do not keep the default beyond a local machine.

## Claude login (plugin)

`config/openchamber/opencode.json` loads the community plugin `opencode-claude-auth` (pinned `3.0.1`, MIT). It reads Claude Code's OAuth credentials from `/home/openchamber/.claude/.credentials.json` and refreshes them itself, so OpenChamber's OpenCode can use a Claude account.

- The directory is a bind mount of `.runtime/openchamber/claude` (git-ignored). The OpenChamber login is its own OAuth session, separate from the one `claude-api` uses (`just login`), so token refreshes cannot invalidate each other.
- Plugins need OpenCode 2.0+ (`plugins` key). The plugin's 2.x line is for OpenCode 1.x; do not downgrade it here.
- Sign in once from your own terminal: `just login openchamber` (inside Claude Code: `! just login openchamber`). It runs `claude auth login` in a one-off container of the already built `claude-agent` image, as uid 1000, writing into that directory; the OpenChamber image itself has no `claude` CLI. `just login openchamber status` reports whether a login exists, without printing it.
- Then, in the UI: connect **Anthropic**, choose **Import Claude Code subscription**, then pick a model under Anthropic.

**Providers and outbound calls.** Only Anthropic is offered. `opencode.json` sets `enabled_providers: ["anthropic"]` and disables `opencode` (OpenCode Zen: pay-per-use, free models, sends prompts to opencode.ai) and `claude-agent` (an OpenCode built-in that shells out to a `claude` CLI this image does not have, so it can only show "Claude Code is not installed"; it is not our plugin). The compose file also sets `OPENCODE_DISABLE_AUTOUPDATE`, `OPENCODE_DISABLE_MODELS_FETCH`, `OPENCODE_DISABLE_FREE_MODELS` and `OPENCHAMBER_PUSH_RELAY_DISABLED`. Not verified: whether OpenChamber's own UI sends any usage analytics; the bundle contains references to analytics libraries and no single switch for them was found.

**Terms.** The plugin README states that Anthropic's terms say Pro/Max subscription tokens should only be used with official Anthropic clients, and that the plugin is a community workaround that may stop working if Anthropic changes its OAuth. Use an account you are allowed to use this way, at your own discretion.

## Secrets and state

| Path (git-ignored) | Purpose |
|---|---|
| `.runtime/secrets/openchamber/ui_password` | UI password (default `openchamber`, see above), a Docker secret. `config/openchamber/scripts/generate-secrets.sh` writes it (run by `just sandbox`); the wrapper entrypoint exports it for the image, which passes it to the server as `--ui-password`. |
| `.runtime/openchamber/claude` | Claude login (`.credentials.json`). Empty until someone logs in. Delete the file to revoke. |
| `.runtime/openchamber/cache` | OpenCode's npm plugin cache (`opencode-claude-auth` is downloaded on first use, needs internet once). |
| `.runtime/openchamber/{opencode-config,opencode-share,opencode-state,app,workspaces}` | OpenCode config dir, data, state, OpenChamber settings, project checkouts. |

Verified in isolation (image 2.9.1, no Claude login): the server starts, `/api/config/settings` returns 401 without the password, and `/api/plugin` lists `griffinmartin.claude-auth` (`opencode-claude-auth@3.0.1`) as an active package plugin. Not verified: the Anthropic login itself and a model call (they need your Claude account), and the Traefik/Authelia route on the live stack.

## Isolation and known limits

- `exec` network only, no Docker socket, no published ports, all capabilities dropped, `no-new-privileges`, memory/CPU/pids limits (`FORGE_OPENCHAMBER_MEMORY_LIMIT`, `FORGE_OPENCHAMBER_CPUS`).
- Unlike the agent containers the root filesystem is writable (the image installs plugins and writes its home); persistence is limited to the bind mounts above.
- Anyone who has the UI password (including other `exec` containers, which can reach it directly) can run model-driven tools with the Claude login inside this container, which can reach the internet and the other `exec` services (Gitea). The credential is readable by that process by design.
- The image takes the UI password only from the environment and passes it on the server's command line, so it is visible to processes inside the container.
