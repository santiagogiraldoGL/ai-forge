# Wave 04 — Validation and Handoff

**Status:** planned  
**Prerequisite:** Wave 03 gate validated.  
**Goal:** prove reproducibility, security, persistence, functional workflows, recovery and operator readiness.

| Task | Exclusive ownership | Validation deliverable |
|---|---|---|
| W04-A Provisioning | `tests/provisioning/**` | Fresh-host `just init → provision → up`, idempotence and teardown/startup |
| W04-B End-to-end | `tests/e2e/**` | Issue → delegated jobs → PR → CI/review → recorded outcome |
| W04-C Recovery | `tests/recovery/**` | Backup, restore, interrupted worker recovery, durable state consistency |
| W04-D Security | `tests/security/**` | Secrets, webhook signatures, scope checks, container privileges, approval gate |
| W04-E Observability | `tests/observability/**` | Log/metric continuity, run ID tracing, alert/diagnostic readiness |
| W04-F Operator guide | `docs/runbook/**` | Local install, upgrades, credential rotation, backup/restore, troubleshooting |

Jobs remain disjoint. The lead aggregates reports into one release gate and updates `PLAN.md` only when checks are demonstrably satisfied. Record all results in `wave/evidence/W04-GATE.md`.

**Complete when:** all release acceptance items in `PLAN.md` are checked with evidence, and the repository can provision and operate the local factory via documented Just commands.
