# Forge Orchestration Event Contract (design baseline)

This is a planning contract for Wave 03. Final versioned API schemas are established by the lead at the beginning of that wave, before parallel implementation.

## Event sources

- Gitea issue create/update/comment/assign, PR open/update/review and action-run status via signed webhooks.
- Cron scheduler for periodic backlog polling and reconciliation of missed events, stale claims and retries.
- Internal agent messages / @mentions are interpreted by the dispatcher with an allowlist of agent identities and project permissions.

## Core records

- `ForgeProject`: Gitea repo identity, execution policies and knowledge sources.
- `ForgeRun`: immutable run ID, project/issue, current state, worker identity, timeouts and budgets.
- `ForgeTask`: role, dependencies, exclusive worktree, assignment and completion evidence.
- `ForgeWave`: dependency graph and tasks coordinated from a parent run.
- `ForgeEvent`: source, external delivery ID, time, payload checksum and processing outcome.
- `ForgeReview`: PR reference, CI checks, reviewer outcome and merge-approval status.

## State machine

`queued → claimed → running → waiting_for_ci → reviewing → ready_for_approval → completed`

Exceptional states: `retry_wait`, `blocked`, `failed`, `cancelled`. Every state transition is persisted with actor, timestamp and correlation/run ID. A retry creates a new **attempt** under the same run; deduplication prevents duplicate dispatches of one delivery event.

## Idempotency and safety

- Verify webhook signatures before enqueue; preserve the delivery ID as an idempotency key.
- Enforce uniqueness of active issue claims within a project.
- Require explicit agent and tool allowlists for mention-triggered delegation.
- Bound retries, runtime, concurrency, token consumption and queue depth per project.
- Mark review as independent of implementation; merge requires documented approval policy and passing CI.
- Record all external effects (branch creation, comment, PR, status change) with correlation IDs to enable retries without duplicate actions.

## Expected workflow

1. Backlog issue is labeled for automation.
2. Webhook or reconciliation job records a normalized event.
3. Dispatcher validates claim, policy, dependencies and worker budget.
4. OpenCode/Claude worker clones project into its own worktree, executes task and emits a branch/PR.
5. Gitea Actions runs CI; reviewer agent posts review evidence.
6. Forge records outcome in PostgreSQL, updates issue/PR, and queues dependent tasks or knowledge refresh.
