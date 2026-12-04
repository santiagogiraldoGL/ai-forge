# Agentic Forge — Master Plan

**Target path:** `~/Documents/Gorilla/ai-forge`  
**Git policy:** GitHub-hosted (`gorillalogic/ai-forge`); changes land via task-branch pull requests  
**Runtime:** Docker Compose  
**Provisioning:** Terraform Docker provider + Just  
**Execution:** orchestrator delegates feature work to disjoint subagents and validates integration.

## Product goal

Provision a local software factory that turns a Gitea backlog into coordinated OpenCode/Claude agent work: claim issues → delegate waves → implement in isolated workspaces → create PRs → run Gitea Actions/automated reviews → report status and refresh knowledge.

## Component map

| Plane | Components | Responsibility |
|---|---|---|
| Identity/edge | Traefik, Authelia, LLDAP | Local reverse proxy, access control and user directory |
| Source/delivery | Gitea, Gitea MCP, Gitea Actions runners | Backlog, branches, PRs, CI and agent tool access |
| Agent execution | OpenCode + Claude, agent API, workers | Model/tool runtime and repository modifications |
| Orchestration | Forge API, dispatcher, delegation, review | Event ingestion, claims, dependencies, reviews, retries |
| Knowledge | Obsidian + MCP, PageIndex, indexing adapter | Durable decisions and project-document retrieval |
| Observability | Dozzle, Grafana, Loki, Alloy | Service logs, correlated agent-run telemetry and dashboards |
| Management | Dockhand | Local Docker operations and service visibility |
| Persistence | PostgreSQL, named Docker volumes | Durable factory state and service data |

## Ownership model

- **Terraform:** Docker networks and persistent named volumes. State remains local and ignored.
- **Compose:** Container definitions, mounts, health checks and service networks; one project name `ai-forge`.
- **Justfile:** Single operator interface that validates prerequisites, applies Terraform, starts Compose modules, bootstraps integrations and executes checks.
- **Gitea:** Canonical record of project source, issues, PRs and CI status; distinct from this local infrastructure Git repository.
- **Forge PostgreSQL:** Durable run state, event deduplication, task claims and execution attempts.
- **Dockhand:** Operational inspection; repository definitions remain canonical.

## Frozen foundation contract

See `docs/contracts/platform.md` for paths, networks, volumes and environment variable names; `docs/contracts/forge-events.md` for event/run semantics; `docs/contracts/security.md` for privilege separation. Update these via a lead-approved contract decision **before** delegating work that depends on the change.

## Operator interface (to be implemented in Wave 00)

| Command | Expected behavior |
|---|---|
| `just init` | Verify prerequisites, create ignored local configuration from template and runtime paths |
| `just plan` | Format/validate Terraform, preview infrastructure changes |
| `just provision` | Apply Terraform-managed Docker primitives |
| `just up` | Start the complete Compose service group |
| `just bootstrap` | Idempotently initialize Gitea, runner, MCP, auth and integrations |
| `just doctor` | Check health endpoints, service connectivity and credentials without exposing secrets |
| `just test` | Run smoke, integration and factory end-to-end validations |
| `just logs` | Print/follow selected service logs |
| `just backup` | Snapshot persistent state, Git service data and knowledge |
| `just down` | Stop services while retaining data |

## Wave execution

| Wave | Goal | Parallel delivery | Status | Gate |
|---|---|---|---|---|
| [00](wave/00-foundation.md) | Repo/contracts, Terraform, Compose, Just | W00-B, W00-C, W00-D | **validated** (gate: [W00-GATE](wave/evidence/W00-GATE.md)) | Terraform/Compose/Just checks |
| [01](wave/01-services.md) | Identity, SCM, agents, knowledge, telemetry, management | W01-A to W01-F | planned | All service health checks |
| [02](wave/02-integrations.md) | Auth, Gitea, agent, knowledge and observability wiring | W02-A to W02-E | planned | Cross-service smoke tests |
| [03](wave/03-orchestration.md) | Forge issue-to-PR autonomous loop | W03-A to W03-F | planned | Agent issue-to-reviewed-PR test |
| [04](wave/04-validation.md) | Provisioning/recovery/security/e2e validation and handoff | W04-A to W04-F | planned | All release acceptance checks |

### Foundation status

- **W00-A: validated.** Planning scaffold, local Git repository, contracts, wave specs and delegation briefs exist.
- **W00-B/C/D: validated** via PRs #2-#4 and the Wave 00 gate. Open follow-up: `.env.example` was not updated by W00-C (permission denied to the agent); the pre-existing scaffold template is in use.
- **Runtime and downstream gates: not run.** Docker, Terraform, Just, coding subagents and the developer's macOS filesystem are not accessible from the scaffold-authoring environment.

## Cross-wave gates

The lead integrates all disjoint contributions, runs the gate in the intended Docker environment, captures proof in `wave/evidence/` and updates this document. Dependencies: 00 → 01 → 02 → 03 → 04. Jobs within a wave run concurrently only where their owned paths do not overlap.

## Release definition of done

- [ ] `just init`, `just plan`, `just provision`, `just up`, `just bootstrap`, `just doctor` work on the target host.
- [ ] Terraform/Compose/Just produce a reproducible, service-healthy deployment.
- [ ] Traefik, Authelia and LLDAP secure the management UIs.
- [ ] Gitea issues, MCP, runners, commits and PR feedback operate end to end.
- [ ] OpenCode + Claude workers use isolated workspaces; repository projects are available through controlled shared storage.
- [ ] Obsidian and PageIndex expose project knowledge through scoped tools.
- [ ] Grafana/Loki/Alloy/Dozzle and Dockhand expose service health and run traces.
- [ ] Cron plus verified Gitea webhooks coordinate claims, mentions, delegation and bounded retries.
- [ ] A labeled issue results in a reviewed PR with CI evidence and traceable status.
- [ ] Security, backup/restore and fresh-start checks are demonstrated.
- [ ] Every wave contains task reports, validation evidence and lead approval.

## Decisions

1. Compose is the application runtime; Terraform provisions Docker primitives; Just exposes operational recipes.
2. Forge agent runs are disposable; Git/DB/object artifacts are durable.
3. PageIndex indexes prepared supported project documents; code navigation uses repo tools initially.
4. Privileged Docker management is isolated from agents; changes to production-like infrastructure require explicit approval.
5. The infrastructure Git repository has only the `origin` GitHub remote (`gorillalogic/ai-forge`) and no tracked credentials, service state or clones.
