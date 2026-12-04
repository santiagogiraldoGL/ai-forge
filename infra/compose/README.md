# Compose foundation

`compose.yaml` is the shared base for the single Compose project `ai-forge`. It declares no workloads. It only references the Docker networks and named volumes that Terraform (`infra/terraform`) creates, all as `external: true`. Compose never creates them, so run `just provision` (Terraform) first.

## Module ordering

Always pass the same project name and the same ordered `-f` list (Just owns this list). The base comes first, then overlays in this order:

| Order | File | Domain | Owner |
|---|---|---|---|
| 0 | `compose.yaml` | base: project, external networks and volumes | W00-C |
| 1 | `compose.identity.yaml` | Traefik, Authelia, LLDAP | W01 |
| 2 | `compose.scm.yaml` | Gitea, Gitea MCP, Actions runners | W01 |
| 3 | `compose.agents.yaml` | OpenCode + Claude agent API and workers | W01 |
| 4 | `compose.knowledge.yaml` | Obsidian + MCP, PageIndex, indexing adapter | W01 |
| 5 | `compose.observability.yaml` | Dozzle, Grafana, Loki, Alloy | W01 |
| 6 | `compose.management.yaml` | Dockhand | W01 |
| 7 | `compose.factory.yaml` | Forge API, dispatcher, delegation, review (later integration) | W02/W03 |

Each overlay lives next to `compose.yaml`, declares services only, and uses the networks and volumes below by their short keys. Overlays that do not exist yet are skipped.

## External resources (from `docs/contracts/platform.md`)

- Networks: `edge` (`ai-forge-edge`), `app` (`ai-forge-app`), `exec` (`ai-forge-exec`).
- Volumes: `projects`, `vault`, `gitea`, `postgres`, `grafana`, `loki`, `dockhand`, each named `ai-forge-<key>`.

## Rules for overlays

- Publish only the edge proxy, bound to `${FORGE_BIND_ADDRESS}` (default `127.0.0.1`). Keep databases, worker APIs and MCP bridges on `app`/`exec` without published ports.
- Never mount the Docker socket into agent containers.
- Read secrets from `.env` variables (names will be listed in `.env.example` once it lands); never inline values.

## Validation

**Status:** `.env.example` is pending (intentionally omitted from this change; follow-up task). Until it lands, validation runs without `--env-file` because the base has no variable interpolation:

```bash
docker compose -f infra/compose/compose.yaml config --quiet
```

Once `.env.example` exists, use a local ignored `.env` (never commit it):

```bash
cp .env.example .env
docker compose --env-file .env -f infra/compose/compose.yaml config --quiet
```

For a full stack, add each overlay in the order above:

```bash
docker compose --env-file .env -f infra/compose/compose.yaml -f infra/compose/compose.identity.yaml config --quiet
```

The same applies to the overlay command above: omit `--env-file .env` until `.env.example` exists. `config --quiet` does not need the Terraform resources to exist. Starting services does.
