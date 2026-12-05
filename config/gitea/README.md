# SCM module (W01-B)

PostgreSQL, Gitea, the official Gitea MCP server and a Gitea Actions runner.
Compose overlay: `infra/compose/compose.scm.yaml` (services `postgres`, `gitea`, `gitea-mcp`, `runner`).

## Boundaries

- No published ports. Traefik (identity module) is the only edge entry. Gitea SSH is disabled; clone over HTTPS.
- Networks: `postgres` on `app` only; `gitea` on `edge`, `app`, `exec`; `gitea-mcp` on `app`, `exec`; `runner` on `exec` only (it cannot reach PostgreSQL).
- Durable data: PostgreSQL on volume `ai-forge-postgres`; Gitea repositories and attachments on `ai-forge-gitea`; runner registration state on the host bind `$FORGE_DATA_DIR/scm/runner` (no external volume exists for it in the platform contract).
- PostgreSQL is a shared instance: the `gitea` database and role are created by `postgres/init/10-gitea-database.sh` on first initialisation. Later modules (Forge) add their own databases and roles, never reuse `gitea`.
- No Docker socket anywhere in this module and nothing is privileged. The runner image is the plain `gitea/runner` image (no bundled Docker daemon) and runs jobs in **host mode** (label `forge-host:host`), as the unprivileged `FORGE_SCM_UID` inside the runner container. Host-mode jobs are not isolated from each other or from the runner's data: run only trusted repositories on it. Container-based job isolation would need a Docker daemon, which this module deliberately excludes; an approved privileged pipeline is out of scope here.
- The Traefik route for `git.forge.localhost` is active as `config/identity/traefik/dynamic/20-gitea.yaml` (adapted from `traefik/git-route.yaml`, kept as the template). It is deliberately not behind forwardAuth: git-over-HTTP, the API, the runner and MCP use Gitea basic auth or tokens.

## Required environment variables

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `FORGE_DATA_DIR` | yes | none | Absolute host path; the runner state lives in `$FORGE_DATA_DIR/scm/runner` (created by `register-runner.sh`). |
| `FORGE_HTTPS_PORT` | no | `8443` | Used in Gitea `ROOT_URL` (`https://git.forge.localhost:<port>/`). |
| `FORGE_SCM_UID` / `FORGE_SCM_GID` | no | `1000` / `1000` | Runner container user; must own `$FORGE_DATA_DIR/scm/runner`. |
| `GITEA_RUNNER_NAME` | no | `forge-runner-1` | Runner name shown in Gitea. |
| `GITEA_RUNNER_LABELS` | no | `forge-host:host` | Comma-separated runner labels (host mode). Workflows use `runs-on: forge-host`. |
| `GITEA_MCP_ACCESS_TOKEN` | no | empty | Gitea personal access token for the MCP server. Written to `.env` by `scripts/seed.sh services` (read-only token of `forge-worker`). Never commit it. |
| `GITEA_MCP_READONLY` | no | `true` | Hide MCP write tools. Set `false` only for an approved write-capable token. |

None are secrets except `GITEA_MCP_ACCESS_TOKEN`. Add them to `.env.example`/`.env` (not touched by this task).

## Secrets

Docker secret files in `.runtime/secrets/gitea/` (Git-ignored, directory mode 0700):

```bash
config/gitea/scripts/generate-secrets.sh
```

Files: `postgres_password`, `gitea_db_password`, `gitea_secret_key` (generated, existing files are never overwritten) and `runner_registration_token` (empty until registration). Changing `gitea_secret_key` after first start breaks encrypted data in Gitea. Secret files other than the runner token are mode 0644 so the unprivileged container users can read them through the bind mount; the 0700 parent directory restricts host access.

## First-run workflow

1. `config/gitea/scripts/generate-secrets.sh`
2. Start the module: `docker compose -p ai-forge -f infra/compose/compose.yaml -f infra/compose/compose.scm.yaml up -d postgres gitea gitea-mcp` (or the full Just list). The `runner` container also starts and waits (it retries registration every 5 s) until a token exists.
3. Seed Gitea: `scripts/seed.sh services` (idempotent) creates the site admin `admin` (password `adminadmin`, same as the LLDAP admin; also an owner of org `forge`) and bot `forge-worker` (password `forge-worker`; an account with another password is reset), the random admin/worker/MCP tokens, org `forge`, team `workers`, the sample repo `forge/hello-forge`, registers the runner (step 4) and recreates `gitea-mcp` with its token (step 5). It also deletes the former `forge-admin` user (refusing if it owns personal repositories). Logins and tokens go to `.runtime/seed-summary.txt`. Weak credentials are intentional: this is a throwaway local exercise stack and every service is published on `127.0.0.1` only, which is the only reason they are safe. Do not reuse this setup on a reachable host. API tokens and internal service secrets stay random.
4. `config/gitea/scripts/register-runner.sh` (run by the seed; needs `FORGE_DATA_DIR`): waits for Gitea healthy, runs `gitea actions generate-runner-token`, writes the token to the secret file, starts the runner and waits for `/data/.runner`. It restarts the runner after writing the token, because the image reads the token file only at container start. Re-running is a no-op once registered (`--force` re-registers).
5. `GITEA_MCP_ACCESS_TOKEN` and the `gitea-mcp` recreate are done by the seed. Endpoint inside the stack: `http://gitea-mcp:8080/mcp` (POST), health `/healthz`.

If the postgres volume already existed before the first run (init scripts only run on an empty volume), run the init script manually: `docker compose ... exec -T postgres sh /docker-entrypoint-initdb.d/10-gitea-database.sh`. It is idempotent.

## Validation

```bash
FORGE_DATA_DIR=/tmp/forge-data docker compose -f infra/compose/compose.yaml -f infra/compose/compose.scm.yaml config --quiet
tests/smoke/scm/static.sh   # no daemon needed
tests/smoke/scm/run.sh      # needs the running, registered stack
```

## Image pins (verified with `docker buildx imagetools inspect`)

`postgres:17.6-alpine`, `gitea/gitea:1.27.2-rootless`, `docker.gitea.com/gitea-mcp-server:1.13.0`, `gitea/runner:5.1.0` (successor of `gitea/act_runner`; entrypoint `tini -- run.sh` with `GITEA_RUNNER_REGISTRATION_TOKEN_FILE` support confirmed from the image config and upstream docs).

## Unverified at runtime (no containers were started)

- Gitea `GITEA__section__KEY__FILE` secret variables, the `/api/healthz` response body (`"pass"`) and `wget` in the rootless image.
- `gitea actions generate-runner-token` through `compose exec` as the image's default user.
- Runner healthcheck is "registered" only (the image defines none); a registered but crashed daemon is not detected. Host-mode jobs need tools (node, git) present in the runner image; the image ships git and bash only.
- Workflow checkout inside the runner uses Gitea's `ROOT_URL` (`git.forge.localhost`), which does not resolve to Traefik from inside the `exec` network. The integration wave must add a network alias or `[actions] DEFAULT_ACTIONS_URL`/hosts mapping.
- `INTERNAL_TOKEN` is left to Gitea (regenerated per start, in-container only).
