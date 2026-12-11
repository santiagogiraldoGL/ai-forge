# Agentic Forge

A **local-first, issue-driven agentic software factory**, designed for Docker Compose provisioning via Terraform and Just. Gitea owns issues, repositories, PRs and CI; OpenCode + Claude perform engineering work; Forge coordinates delegated work; PageIndex and Obsidian provide project knowledge; Grafana/Dozzle observe the platform; Traefik/Authelia/LLDAP and Dockhand operate the services.

## Project location and state

- **Destination on the developer machine:** `~/Documents/Gorilla/ai-forge`
- **Git:** GitHub remote `origin` is `gorillalogic/ai-forge` (private). Work lands through task-branch pull requests that the lead merges after validation.
- **Current milestone:** planning and delegation scaffold established. Service implementations are specified, **not yet implemented or deployed**.
- **Execution:** an orchestrator delegates disjoint jobs to coding subagents and validates every completion gate.

## Start an implementation session

1. Read [`AGENTS.md`](AGENTS.md), then [`PLAN.md`](PLAN.md), then [`wave/00-foundation.md`](wave/00-foundation.md).
2. Confirm the development host has Docker Engine/Desktop, Docker Compose v2, Terraform, Just and Git.
3. Have the orchestrator **delegate W00-B, W00-C and W00-D to independent subagents** in separate local worktrees. Each task has a ready-to-use brief in [`wave/tasks/`](wave/tasks/).
4. Collect artifacts and validation logs; integrate and run the Wave 00 gate.
5. Update `PLAN.md` and the wave record before starting Wave 01.

The operator commands are defined in [`PLAN.md`](PLAN.md) and implemented in the `Justfile` and `scripts/`: `just init`, `just plan`, `just provision`, `just up`, `just bootstrap`, `just doctor`, `just test`, `just smoke`, `just logs`, `just backup`, `just down`, plus `just sandbox`.

## Quick start (sandbox)

After `just provision` has created the Docker networks and volumes:

```bash
just sandbox --non-interactive --generate-passwords --data-dir "$HOME/ai-forge-data"
# or: bash scripts/sandbox.sh --help
```

The sandbox leaves your checkout alone; add `--pull` to run `git pull --ff-only origin main` first.

It generates secrets, starts and seeds the whole stack (users, Gitea org/repo/tokens, runner, routes) and runs the smoke tests. The seeded logins (username / password pairs) and the random API tokens are printed on the terminal at the end and saved to `.runtime/seed-summary.txt` (mode 600, git-ignored); they are not written to the run log.

| Login | Username | Password |
|---|---|---|
| Admin (LLDAP admin, group `forge-admins`, Authelia user and Gitea site admin) | `admin` | `adminadmin` (LLDAP requires at least 8 characters, so `admin` is impossible) |
| Developer | `developer` | `developer` |
| Gitea bot | `forge-worker` | `forge-worker` |
| Grafana admin | `admin` | `admin` (override with `--grafana-password-file`) |

Weak credentials are intentional: this is a throwaway local exercise stack and every service is published on `127.0.0.1` only, which is the only reason they are safe. Do not reuse this setup on a reachable host. API tokens and internal service secrets stay random. `--generate-passwords` is still accepted but no human login is generated any more; Gitea/claude-api/opencode tokens, database passwords and the Authelia/LLDAP secrets are always random. A stack seeded earlier with random passwords converges to these values when `just sandbox` (or `scripts/seed.sh`) is re-run. Supply `ANTHROPIC_API_KEY` yourself for the agents. The script is safe to re-run.

## Dashboard and trusted HTTPS

- `https://forge.localhost:8443` is the landing page: every app of the stack with links, short descriptions and the demo logins (Authelia login first). Config: `config/dashboard/`.
- Trusted HTTPS (Brave/macOS): `just sandbox` runs `scripts/certs.sh`, which creates a mkcert certificate for `forge.localhost` and `*.forge.localhost`. Run this once yourself (it modifies the macOS trust store and asks for your password), then quit and reopen Brave:

  ```bash
  mkcert -install
  ```

  Firefox: the same command also covers Firefox when its profile is found. Undo with `mkcert -uninstall`. Details and verification: [`config/identity/README.md`](config/identity/README.md#trusted-https-bravemacos).

## CMS example SDLC

`just sandbox` also seeds `forge/cms-example`: a Hugo + Decap CMS site with a 12-issue backlog (some handed to `@forge-worker`), a Gitea Actions CI workflow, and a pipeline that publishes the site locally at `https://cms.forge.localhost:8443` through Dockhand and Traefik. The deploy wiring widens the Docker socket proxy for Dockhand; set `FORGE_ENABLE_CD=0` to skip it. Walkthrough, boundaries and unverified notes: [`config/cms/README.md`](config/cms/README.md).

## Structure

- `AGENTS.md`: lead/subagent working agreement and quality bar.
- `PLAN.md`: architecture, project decisions, wave status and definition of done.
- `wave/`: wave tasks, validation gates, delegation briefs and evidence.
- `docs/contracts/`: frozen interfaces enabling parallel changes.
- `infra/terraform/`: provider-managed Docker networks and durable volumes (W00-B).
- `infra/compose/`: service lifecycle and modular Compose definitions (W00-C, W01).
- `services/`: Forge orchestration/API workers (W03).
- `config/`, `agents/`, `scripts/`, `tests/`: delegated implementation areas.

## Security and state

Configuration templates are versioned. Local credentials, Terraform state, runtime volumes, source-code clones and Obsidian vault data are not part of this repository. Agent workloads do not inherit Docker socket access or platform-administrator tokens. The detailed boundaries are in [`docs/contracts/security.md`](docs/contracts/security.md).
