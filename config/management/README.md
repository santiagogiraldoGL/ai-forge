# Management (Dockhand) - W01-F

Overlay: `infra/compose/compose.management.yaml`. Smoke tests: `tests/smoke/management/`.

## What runs

| Service | Image (pinned) | Network | Purpose |
|---|---|---|---|
| `docker-socket-proxy` | `tecnativa/docker-socket-proxy:3.4` | `docker-api` (internal) | Only container that mounts the host Docker socket (bind mount `:ro`). Filters the Docker API. |
| `dockhand` | `fnsys/dockhand:v1.0.60` | `edge`, `docker-api` | Web UI on port 3000 (no published port). State in volume `dockhand` at `/app/data` (SQLite). |

Route: `dockhand.forge.localhost` through the identity module's Traefik (labels on the service). No ports are published by this module.

## Socket access model

- Dockhand does **not** mount `/var/run/docker.sock`. It talks to `tcp://docker-socket-proxy:2375`.
- The proxy defaults to **read-only**: `POST=0`, so only `GET`/`HEAD` are forwarded. Granted reads: containers (incl. logs), images, networks, volumes, info, system, events, version, ping. Always denied: `AUTH`, `SECRETS`, `EXEC`, `BUILD`, `COMMIT`, `CONFIGS`, `PLUGINS`, swarm APIs.
- The proxy sits on a private `internal: true` network, `ai-forge-docker-api`, shared with Dockhand only. Agents/runners on `app`/`exec` cannot resolve or reach it, which satisfies the contract rule that agents cannot reach the Docker host API.
- Deviation from the overlay convention: that network is declared in this overlay (not Terraform-managed) because the three external networks would otherwise let agents on `app`/`exec` reach the proxy. Lead may move it into Terraform later.
- With the CMS example seeded (default), the proxy runs with write access so Dockhand can deploy the `cms-example` stack from `forge/cms-example`. `BUILD` and `EXEC` stay `0` (the stack uses prebuilt images). The proxy network is unchanged, so agents and runners still cannot reach it; Dockhand itself stays behind Authelia (forge-admins). Pushes to the repository reach Dockhand's stack webhook directly from Gitea over the internal network, signed with a per-stack secret, and Traefik exposes no Dockhand route for them.
- Enabling operations is an explicit opt-in in `.env` (see variables). Note that `POST=1` allows creating containers, which is effectively host-level power; only enable it for an operator session and revert. Stack deployment from Dockhand needs `POST=1` plus more API groups than the default grants.

## First-run setup (automated)

`scripts/seed.sh services` registers the Docker environment `ai-forge` (`docker-socket-proxy:2375`, plain HTTP) through Dockhand's API and checks that containers are listed; steps 2 and 3 below are therefore done for you. Authentication (step 1) is intentionally left disabled: the route `config/identity/traefik/dynamic/40-management.yaml` puts Dockhand behind Authelia, restricted to `forge-admins`. Enable Dockhand's own authentication in Settings only if you want a second login.

Manual equivalent:

1. Dockhand starts with authentication disabled. Before routing it beyond loopback, enable authentication in Dockhand (Settings > Authentication) and/or attach the Authelia middleware (W02).
2. Dockhand's built-in "local" environment expects `/var/run/docker.sock`, which is intentionally absent. Add an environment of type direct TCP/Docker API pointing at host `docker-socket-proxy`, port `2375`, no TLS (private internal network).
3. Confirm containers appear.

## Required environment variables

| Variable | Required | Default | Notes |
|---|---|---|---|
| `DOCKHAND_ENCRYPTION_KEY` | yes | none (compose fails with "set in .env") | Base64 AES-256 key for Dockhand credential encryption. Generate with `openssl rand -base64 32`. Keep it with backups; losing it makes stored credentials unreadable. |
| `FORGE_DOCKER_SOCKET_PATH` | no | `/var/run/docker.sock` | Host socket path (only the proxy mounts it). |
| `DOCKHAND_PROXY_POST` | no | `0` | `1` allows write API calls through the proxy. |
| `DOCKHAND_PROXY_DELETE` | no | `0` | `1` allows `DELETE` calls (removing containers, networks, volumes), which a stack redeploy needs. |
| `FORGE_ENABLE_CD` | no | enabled | The CMS example deploy seed (`scripts/seed/cms-deploy.sh`) sets `DOCKHAND_PROXY_POST`, `_DELETE` and `_ALLOW_*` to `1` so Dockhand can deploy the `cms-example` stack. Set `FORGE_ENABLE_CD=0` in `.env` to seed the repo and backlog without that wiring; then reset the proxy variables to `0` and recreate `docker-socket-proxy` to revoke it. |
| `DOCKHAND_PROXY_ALLOW_START` / `_ALLOW_STOP` / `_ALLOW_RESTARTS` | no | `0` | Finer-grained start/stop/restart control. They take effect when `POST=0` as documented by the proxy project (they are the narrower alternative to `POST=1`). |

## Licensing review (Dockhand)

Sources: Dockhand repository README and `LICENSE.txt` (Finsys/dockhand on GitHub), reviewed 2026-12-04. This is an engineering reading, not legal advice.

- License: **Business Source License 1.1** with an Additional Use Grant. Each version converts to **Apache 2.0** four years after it is first publicly distributed.
- Free without a Commercial License: development, testing, staging, CI/CD, evaluation, demos and training (not "production use"); personal non-commercial use; non-profits; schools and research institutions; sole operators on their own infrastructure that no employee uses alongside them.
- Requires a Commercial License: any other production use, including use by or on behalf of a company, public body or other organization that has employees. Offering Dockhand to third parties as a hosted/managed/SaaS product is not permitted by the grant.
- Intended use here: a local, single-host software factory. For a personal/evaluation/dev/test local setup this is covered. If Gorilla Logic (or a client) runs this stack as a live system for employees, that is production use by an organization with employees and needs a Commercial License (or Dockhand should be dropped; all other services work without it, and Dozzle plus the CLI cover inspection). Decision owner: lead / engagement legal. Not resolved by this task.
- Enterprise features (for example RBAC) are separate from the license grant and not required by this module.

## Verification notes and uncertainty

- Image names/tags verified on Docker Hub (`fnsys/dockhand` has `v1.0.60`; `tecnativa/docker-socket-proxy` has `3.4`). Dockhand ships frequent releases; bump the pin deliberately.
- Dockhand health: the image's own Dockerfile healthcheck is `curl -fs http://localhost:${PORT:-3000}/`; the overlay uses the same check. No dedicated health path is documented.
- Unverified without running containers: the proxy's `wget` healthcheck on `127.0.0.1:2375` (busybox wget assumed present; if the proxy listens only on IPv6/other address, adjust); whether the Dockhand entrypoint drops privileges (no `PUID`/`PGID` set, so it runs as the image default); that `ALLOW_*` variables behave as above on 3.4.
