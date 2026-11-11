# Wave 03 — Autonomous Agent Orchestration

**Status:** planned  
**Prerequisite:** Wave 02 gate validated.  
**Goal:** create a durable, event-driven issue-to-PR factory supporting delegation waves, cron reconciliation and independent review.

## Interface-first delegation

The lead finalizes versioned API/event schemas in `docs/contracts/forge-events.md` before starting these jobs. Each implementation uses the frozen schemas and independently owned directories. Keep PostgreSQL as the durable state store, with idempotency keys for Gitea webhook deliveries.

| Task | Exclusive ownership | Deliverable |
|---|---|---|
| W03-A Forge API | `services/forge-api/**`, `tests/forge-api/**` | Project/run/task API, PostgreSQL schema/migrations, state transitions and auth |
| W03-B Dispatcher | `services/forge-dispatcher/**`, `tests/forge-dispatcher/**` | Verified Gitea webhooks, cron reconciliation, issue claims, replay/dedup, retry scheduling |
| W03-C Worker | `services/forge-worker/**`, `tests/forge-worker/**` | OpenCode job lifecycle, isolated per-run worktrees, resource/time budgets, branch push |
| W03-D Delegation | `services/forge-delegation/**`, `tests/forge-delegation/**` | Mentions parsing, explicit agent allowlists, task dependencies and wave coordination |
| W03-E Review | `services/forge-review/**`, `tests/forge-review/**` | PR and CI webhook processing, independent agent review and merge policy state |
| W03-F Knowledge refresh | `services/knowledge-indexer/**`, `tests/knowledge-indexer/**` | Project document extraction, supported PageIndex inputs and Obsidian run summaries |

## Serial integration and acceptance

A separate W03-G integration job owns `infra/compose/compose.factory.yaml`, `tests/e2e/**` and corresponding bootstrap/Just changes (after parallel jobs finish). The lead validates an issue → agent wave → isolated commits/PR → Gitea CI → independent review → status/knowledge refresh, including failed CI, retries, duplicate webhooks and expired claims.

Record correlation IDs, command results, PR link in local Gitea, task branches and evidence in `wave/evidence/W03-GATE.md`.

**Complete when:** an issue produces a reviewable PR with automated CI and review feedback, and the factory safely resumes/retries an interrupted run without duplicate side effects.
