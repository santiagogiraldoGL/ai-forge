# Foundation Contract (frozen for Wave 00)

This contract enables W00-B/C/D to work concurrently with non-overlapping file ownership. Any proposed change is coordinated by the lead before delivery.

## Names and persistence

- Project: `ai-forge` (Compose project name).
- Docker networks, provisioned by Terraform, exposed as Compose `external: true`:
  - `ai-forge-edge`: Traefik and front-door service endpoints.
  - `ai-forge-app`: internal API/services/data.
  - `ai-forge-exec`: agent/runner execution boundary.
- Terraform-provisioned named volumes (Compose `external: true`):
  - `ai-forge-projects`: shared project clones, accessible writable only to appointed agent service(s) and read-only to documentation indexing.
  - `ai-forge-vault`: Obsidian Markdown knowledge, consumed through controlled MCP.
  - `ai-forge-gitea`, `ai-forge-postgres`, `ai-forge-grafana`, `ai-forge-loki`, `ai-forge-dockhand`: durable service state.
- Isolated per-run workspaces: ephemeral host paths or task-specific volumes with unique run IDs. Never reuse shared writable directories between parallel agents.
- Local host data (if needed): `FORGE_DATA_DIR`, an **absolute** host path supplied in ignored `.env`.
- Terraform state: `infra/terraform/terraform.tfstate` (ignored, local).

## Host routing and TLS

- Hostnames: `git.forge.localhost`, `auth.forge.localhost`, `agents.forge.localhost`, `vault.forge.localhost`, `grafana.forge.localhost`, `logs.forge.localhost`, `dockhand.forge.localhost`, `cms.forge.localhost` (published example site; file route `80-sites.yaml`), `openchamber.forge.localhost` (OpenCode web UI, its own password and no Authelia; file route `90-openchamber.yaml`).
- Local default ports from `.env.example`: `FORGE_HTTP_PORT=8080`, `FORGE_HTTPS_PORT=8443`.
- Publish the edge proxy to `127.0.0.1` by default. Keep databases, worker APIs, MCP bridges and Docker management on internal networks or authenticated routes.
- Integration wave owns local certificate trust and protected routes; never hardcode public certificates or credentials.

## Compose interface

- `infra/compose/compose.yaml` is the shared base/aggregation contract and is owned by W00-C (later the integration owner).
- Each Wave 01 service job owns exactly one `compose.<domain>.yaml` module and its corresponding `config/<domain>/` tree.
- Each module declares services and uses precreated external networks/volumes; only Terraform creates those resources.
- All Compose operations must use the same compose project name and deterministic ordered `-f` list as implemented by Just.
- W00-C may provide an empty/minimal base and document overlays; it must **not** preimplement other Wave 01 service modules.

## Environment variables

W00-D handles `.env` initialization from `.env.example`; W00-C owns `.env.example` updates. No interpolated variables should be necessary for `docker compose config --quiet` beyond documented placeholders. Never commit `.env`.

## Operations boundaries

- W00-B owns only `infra/terraform/**`.
- W00-C owns only `infra/compose/compose.yaml`, `infra/compose/README.md` and `.env.example`.
- W00-D owns only `Justfile` and `scripts/**`.
- Lead owns `AGENTS.md`, `PLAN.md`, `wave/**`, `docs/contracts/**` and integration approvals.

## Service to runtime contract

Agent workers use OpenCode/Claude credentials from their restricted environment, write branches/PRs through scoped Gitea credentials, and log a Forge run ID. PageIndex's initial input contract is **prepared text-based PDF documents**, not native arbitrary source-code files; indexer obtains read-only snapshots of project documentation. Obsidian vault is persistent and write access is mediated by the configured MCP/API bridge.
