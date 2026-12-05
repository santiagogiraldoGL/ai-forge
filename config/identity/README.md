# Identity module (W01-A)

Traefik (edge proxy), Authelia (forward-auth IdP) and LLDAP (user directory).
Compose overlay: `infra/compose/compose.identity.yaml`.

## Boundaries

- Traefik is the only service that publishes host ports: `${FORGE_BIND_ADDRESS:-127.0.0.1}:${FORGE_HTTP_PORT:-8080}` (redirects to HTTPS) and `...:${FORGE_HTTPS_PORT:-8443}`. Authelia and LLDAP join only `ai-forge-app`; Traefik joins `ai-forge-edge`, `ai-forge-app` and (only to route `agents.forge.localhost` to `claude-api`) `ai-forge-exec`.
- Traefik uses the **file provider**, so it needs no Docker socket. Routes live in `config/identity/traefik/dynamic/`. Later modules add their routes as extra files there and protect UIs with the `authelia@file` middleware (integration wave).
- TLS uses Traefik's built-in self-signed default certificate. Local certificate trust (e.g. mkcert) is owned by the integration wave. The Traefik dashboard/API is disabled.
- Hostnames: `auth.forge.localhost` (Authelia portal), `lldap.forge.localhost` (LLDAP admin UI, its own login; an addition to the contract hostname list, needed so operators can create the Authelia bind user).
- Authelia default policy is `deny`; `*.forge.localhost` requires `one_factor`. Tighten to `two_factor` once TOTP enrollment is in place.

## Required environment variables

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `FORGE_DATA_DIR` | yes | none | Absolute host path. Authelia state in `$FORGE_DATA_DIR/identity/authelia`, LLDAP state in `$FORGE_DATA_DIR/identity/lldap` (create both before `up`; owned by the uid below). |
| `FORGE_BIND_ADDRESS` | no | `127.0.0.1` | Host address Traefik binds to. |
| `FORGE_HTTP_PORT` | no | `8080` | Host HTTP port (redirect to HTTPS). |
| `FORGE_HTTPS_PORT` | no | `8443` | Host HTTPS port; also used in Authelia's portal URL. |
| `FORGE_LDAP_BASE_DN` | no | `dc=forge,dc=localhost` (Authelia: `DC=forge,DC=localhost`) | Directory base DN. If overridden, set it consistently for both services (the compose file passes the same variable to each). |
| `FORGE_IDENTITY_UID` / `FORGE_IDENTITY_GID` | no | `1000` / `1000` | Container user for Authelia and LLDAP; must own the data directories and secret files. |

## Secrets

Secret files live in `.runtime/secrets/identity/` (Git-ignored) and are mounted as Docker secrets. Create them with:

```bash
config/identity/scripts/generate-secrets.sh
```

Files: `lldap_jwt_secret`, `lldap_key_seed`, `lldap_admin_password`, `authelia_ldap_bind_password`, `authelia_session_secret`, `authelia_storage_encryption_key`, `authelia_reset_password_jwt_secret`. Existing files are never overwritten, except that `lldap_admin_password` is the fixed `adminadmin` on a fresh install (see below). Changing `lldap_key_seed` or the Authelia storage key after first start breaks existing data.

## First-run bootstrap (automated)

`.runtime/workshop.sh` (or the commands below) does everything; no manual LLDAP clicks are needed.

```bash
config/identity/scripts/generate-secrets.sh                 # secrets (existing files are kept)
mkdir -p "$FORGE_DATA_DIR"/identity/{authelia,lldap}
docker compose ... up -d lldap                              # phase 1: only the directory
scripts/seed.sh identity                                    # creates the bind user, groups, users
just up                                                     # phase 2: full stack, Authelia now binds
```

`scripts/seed.sh identity` is idempotent and uses LLDAP's GraphQL API and `lldap_set_password` inside the lldap container. It creates:

- user `authelia` (password from `authelia_ldap_bind_password`, group `lldap_strict_readonly`): the bind user;
- groups `forge-admins` and `forge-users`;
- users `forge-admin` (forge-admins, password `forge-admin`) and `developer` (forge-users, password `developer`);
- `admin` is LLDAP's own administrator, password `adminadmin` (stored in `lldap_admin_password`). LLDAP rejects passwords shorter than 8 characters (`lldap_set_password` and a startup with `LLDAP_LDAP_USER_PASS` both fail), which is why it is not `admin`. LLDAP applies `LLDAP_LDAP_USER_PASS` only when it creates the admin user and does not re-apply it at restart (tested with v0.6.3), so on an existing install the seed logs in with the old secret value, sets `adminadmin` with `lldap_set_password` and then rewrites the secret file so file and account agree;
- the `authelia` bind password stays random.

Weak credentials are intentional: this is a throwaway local exercise stack and every service is published on `127.0.0.1` only, which is the only reason they are safe. Do not reuse this setup on a reachable host. API tokens and internal service secrets stay random.

Logins and tokens are written to `.runtime/seed-summary.txt` (mode 600, git-ignored; `FORGE_RUNTIME_DIR` overrides the directory). Route files for the other modules live in `traefik/dynamic/` (`20-gitea`, `30-observability`, `40-management`, `50-agents`, `60-knowledge`); `logs`, `dockhand` and `vault` are restricted to `forge-admins` by the Authelia access rules.

Authelia starts only after the bind works, but a missing bind user is not the only way it can fail. Authelia writes `/app/.healthcheck.env` at startup, which fails on a read-only root filesystem and aborts with the unspecific "Errors occurred performing startup checks". `server.disable_healthcheck: true` in `authelia/configuration.yml` avoids that; the compose healthcheck (`wget /api/health`) is what Docker uses.

## Validation

```bash
FORGE_DATA_DIR=/tmp/forge-data docker compose -f infra/compose/compose.yaml -f infra/compose/compose.identity.yaml config --quiet
tests/smoke/identity/run.sh
```

## Image pins (verified against registries)

`traefik:v3.6.25`, `authelia/authelia:4.39.28`, `lldap/lldap:v0.6.3-alpine-rootless`.

## Unverified items (check at first runtime)

- LLDAP `LLDAP_LDAP_USER_PASS_FILE` support and the `/app/lldap healthcheck --config-file /data/lldap_config.toml` healthcheck are from upstream memory, not confirmed in fetched docs.
- Authelia healthcheck uses busybox `wget` against `/api/health`.
- Compose secret files are bind-mounted with host ownership; on Linux hosts they must be readable by `FORGE_IDENTITY_UID`.
