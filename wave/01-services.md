# Wave 01 — Platform Services

**Status:** planned  
**Prerequisite:** Wave 00 gate validated.  
**Goal:** deploy six independently owned Compose service modules with persistence, health checks and runtime configuration.

| Task | Exclusive ownership | Deliverable and checks |
|---|---|---|
| W01-A Identity | `infra/compose/compose.identity.yaml`, `config/identity/**`, `tests/smoke/identity/**` | Traefik, Authelia, LLDAP; proxy/IdP directory health and private port exposure |
| W01-B SCM | `infra/compose/compose.scm.yaml`, `config/gitea/**`, `tests/smoke/scm/**` | Gitea, official Gitea MCP, Actions runner with durable data and registration workflow |
| W01-C Agents | `infra/compose/compose.agents.yaml`, `config/agents/**`, `agents/definitions/**`, `agents/policies/**`, `tests/smoke/agents/**` | OpenCode + Claude headless API, scoped config and isolated workspace configuration |
| W01-D Knowledge | `infra/compose/compose.knowledge.yaml`, `config/knowledge/**`, `tests/smoke/knowledge/**` | Obsidian, MCP access path, PageIndex document processing container and mounts |
| W01-E Observability | `infra/compose/compose.observability.yaml`, `config/observability/**`, `tests/smoke/observability/**` | Grafana, Loki, Alloy, Dozzle, log source labels and dashboard health |
| W01-F Management | `infra/compose/compose.management.yaml`, `config/management/**`, `tests/smoke/management/**` | Dockhand, local Docker visibility and security-scoped socket access |

All six jobs are disjoint. Each implementation must use the Terraform-managed external names in `docs/contracts/platform.md`. W01-D should document PageIndex's supported local source formats; W01-F verifies Dockhand licensing for the intended use.

## Integration gate

After components report ready, a distinct integration task updates only the shared Compose aggregation/Just file list if required. The lead confirms service images, configuration validation, health checks, volumes, network boundaries, secrets and accessible endpoints. Record results in `wave/evidence/W01-GATE.md`.

**Complete when:** every domain Compose module resolves and runs; all expected health checks pass; durable data survives restarts.
