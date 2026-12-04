# Wave 00 — Foundation

**Status:** validated (see evidence/W00-GATE.md)  
**Goal:** establish deterministic Docker infrastructure provisioning, Compose aggregation and Just operations from a frozen contract.

## Preconditions

- Planning scaffold W00-A is validated (Git remote `origin`, `AGENTS.md`, `PLAN.md`, `wave/`, `docs/contracts/`).
- All implementers read `docs/contracts/platform.md` and `docs/contracts/security.md`.
- Developer host has Docker Compose v2, Terraform, Just and Git.

## Disjoint parallel jobs

| Task | Exclusive ownership | Deliverables | Status |
|---|---|---|---|
| **W00-A** | Lead-owned planning files | Repo, roadmap, wave specifications, frozen contracts | validated |
| [W00-B](tasks/W00-B.md) | `infra/terraform/**` | Docker provider, networks, named volumes, outputs | validated |
| [W00-C](tasks/W00-C.md) | `infra/compose/compose.yaml`, `infra/compose/README.md`, `.env.example` | Compose base/module contract and validation | validated |
| [W00-D](tasks/W00-D.md) | `Justfile`, `scripts/**` | `just` commands, idempotent initialization and health-check stubs | validated |

B, C and D may begin simultaneously because `docs/contracts/platform.md` already defines shared names. Work in distinct worktrees; no overlapping file edits.

## Serial integration gate (lead)

1. Review and merge the subagent pull requests into `main`.
2. Run Terraform formatting, `terraform init -backend=false`, `terraform validate` and `terraform plan` against Docker.
3. Run Compose module/config validation with `.env` initialized locally.
4. Confirm `just --list` and documented recipes; execute `just plan`/`just provision`/`just up`/`just doctor` as far as implemented by Wave 00.
5. Confirm `git remote -v` shows only `origin` (`gorillalogic/ai-forge`) and credentials/state are not tracked.
6. Record all results and any host dependencies in `wave/evidence/W00-GATE.md`.

**Complete when:** Terraform and Compose validations pass, durable primitives provision successfully, operator recipes are discoverable and safe to rerun, and the evidence is recorded.
