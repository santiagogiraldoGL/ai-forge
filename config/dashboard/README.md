# Dashboard (gethomepage/homepage)

Landing page at `https://forge.localhost:${FORGE_HTTPS_PORT:-8443}` listing every app of the stack (Identity, Source, Agents, Knowledge, Observability, Management) with links, short descriptions and the demo logins.

- Service: `dashboard` in `infra/compose/compose.dashboard.yaml`, image `ghcr.io/gethomepage/homepage:v2.5.0` (multi-arch, verified with `docker buildx imagetools inspect`). No published ports, no Docker socket, read-only root filesystem, all capabilities dropped, `app` network only.
- Route: `config/identity/traefik/dynamic/70-dashboard.yaml` (`Host(forge.localhost)` with the `authelia` middleware). Authelia needs its own rule for the apex because `*.forge.localhost` does not match `forge.localhost`; the session cookie domain `forge.localhost` already covers it.
- Config: this directory is mounted read-only at `/app/config`. Homepage tries to create missing skeleton files at startup and aborts on a read-only mount, so every file it expects exists (empty where unused). Edit `services.yaml`; Homepage reloads it without a restart.
- Links use the browser-facing URLs; `{{HOMEPAGE_VAR_HTTPS_PORT}}` is filled from `FORGE_HTTPS_PORT`. `siteMonitor` checks use internal service URLs on the `app` network (Authelia, LLDAP, Gitea, Grafana, Dozzle). Agents API and Dockhand sit on other networks and have no status dot.
- `HOMEPAGE_ALLOWED_HOSTS=forge.localhost:${FORGE_HTTPS_PORT:-8443}`: Homepage answers 400 to any other Host header.
- The page shows the fixed weak demo logins of this local exercise stack (127.0.0.1 only, see `scripts/seed/lib.sh`). API tokens and other random secrets must never be added here; `tests/smoke/dashboard/run.sh` fails if a generated secret value appears in this directory.
- Icons are fetched by the browser from the dashboard-icons CDN; without internet access Homepage shows no icon, the links still work.
