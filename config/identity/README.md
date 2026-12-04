# Identity module (W01-A)

Traefik (edge proxy), Authelia (forward-auth IdP) and LLDAP (user directory).
Compose overlay: `infra/compose/compose.identity.yaml`.

## Boundaries

- Traefik is the only service that publishes host ports: `${FORGE_BIND_ADDRESS:-127.0.0.1}:${FORGE_HTTP_PORT:-8080}` (redirects to HTTPS) and `...:${FORGE_HTTPS_PORT:-8443}`. Authelia and LLDAP join only `ai-forge-app`; Traefik joins `ai-forge-edge` and `ai-forge-app`.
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

Files: `lldap_jwt_secret`, `lldap_key_seed`, `lldap_admin_password`, `authelia_ldap_bind_password`, `authelia_session_secret`, `authelia_storage_encryption_key`, `authelia_reset_password_jwt_secret`. Existing files are never overwritten. Changing `lldap_key_seed` or the Authelia storage key after first start breaks existing data.

## First-run bootstrap (manual)

1. `generate-secrets.sh`, then create the two data directories under `$FORGE_DATA_DIR/identity/`.
2. Start LLDAP, then open `https://lldap.forge.localhost:8443` and log in as `admin` with the contents of `lldap_admin_password`.
3. Create user `authelia`, set its password to the contents of `authelia_ldap_bind_password`, and add it to group `lldap_strict_readonly`.
4. Create real users (and groups such as `forge-admins`) for the UIs.
5. Start the stack; Authelia is healthy once its LDAP bind works.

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
