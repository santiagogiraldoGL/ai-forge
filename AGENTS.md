# Agentic Forge — Execution Contract

**Read first:** `PLAN.md`, the active `wave/NN-*.md`, then `docs/contracts/` and the assigned task brief.

## Roles

### Orchestrator (lead)

The lead **coordinates rather than implements feature tasks**. Its responsibilities are to:

1. Maintain the master plan, execution contracts and acceptance criteria.
2. Partition each wave into disjoint jobs with explicit owned paths and dependencies.
3. Delegate implementation to separate coding subagents in separate worktrees.
4. Collect subagent delivery summaries, commits, test output and blockers.
5. Review diffs, integrate finished branches, run validation gates and record evidence.
6. Mark a wave complete **only** when its gate passes and the evidence exists.

The lead can edit orchestration artifacts (`AGENTS.md`, `PLAN.md`, `wave/**`, `docs/contracts/**`), including gate results and contract decisions. It does not silently implement a worker's feature. If a subagent runner is unavailable, it records the implementation as pending; it never represents its own work as delegated work.

### Implementation subagent

- Accept one task ID and read its exact brief before changing files.
- Work only in the paths named in the task's **exclusive ownership** section.
- Preserve frozen interfaces from `docs/contracts/`. Raise proposed interface changes to the lead before editing.
- Add relevant tests, documentation and health checks in the owned paths.
- Verify all tests and document commands/results, including failures.
- Commit on a local task branch; report branch name and commit SHA to the lead.
- Push the task branch to `origin` (`gorillalogic/ai-forge`) and open a pull request against `main`; do not add or change remotes, and never push to `main` directly. Use the `santiagogiraldoGL` GitHub account (`GH_TOKEN=$(gh auth token --user santiagogiraldoGL)`).

### Integration agent

The orchestrator may delegate a **separate integration job**, after parallel jobs finish, to reconcile cross-service configuration in declared shared paths. It is scheduled after component jobs, never concurrently against their ownership.

## Worktrees and parallelism

Example branch/worktree setup from the root Git repository:

```bash
git worktree add ../ai-forge-W00-B -b work/W00-B
git worktree add ../ai-forge-W00-C -b work/W00-C
git worktree add ../ai-forge-W00-D -b work/W00-D
```

Use one agent per worktree and one exclusive path set per task. A job is **parallel-ready** only if its dependencies are met and its owned paths do not overlap another active task. Shared root files, Compose aggregation, database interfaces and environment conventions are owned by a designated integration task or pre-frozen by the lead.

## Task workflow

1. **Claim:** task ID, scope, dependencies, owned paths, expected outputs.
2. **Implement:** changes limited to owned paths; maintain safe defaults.
3. **Validate:** run task-specific tests and record exact commands/output.
4. **Report:** branch, SHA, changed paths, tests, blockers, caveats.
5. **Review:** lead verifies acceptance, tests, security and integration.
6. **Close:** lead writes an evidence record in `wave/evidence/` and updates `PLAN.md` and the wave file.

Statuses: `planned` → `claimed` → `in_progress` → `review` → `validated` (or `blocked`). Only the lead moves work to `validated`.

## Definition of a valid delivery

Every task report must contain:

```text
Task: WNN-X
Branch / commit: ...
Changed paths: ...
Implemented: ...
Validation: <command> => <result>
Security / config impact: ...
Known gaps: ...
Ready for integration: yes/no
```

Tests must be repeatable. A passing build is not a substitute for the wave gate. All credentials remain local and are excluded from Git. Use `.env.example` for variable names; secret values go in ignored `.env` or runtime secrets.

## Platform rules

- `ai-forge` is hosted at `gorillalogic/ai-forge` on GitHub and changes merge via pull request; managed Gitea project repositories are separate and use the local Gitea remote.
- Terraform manages Docker infrastructure primitives; Compose manages service containers; Just coordinates the operator workflow; Dockhand offers inspection and operations.
- Agent execution uses isolated workspaces; shared project repositories provide context and controlled outputs.
- PageIndex reads prepared supported documentation inputs; source-code lookup initially uses Git/filesystem-aware tools.
- Gitea events are authenticated and idempotent. A mention is a signal to the dispatcher, not permission to run arbitrary code.
- Agent containers have minimal access, no Docker socket, bounded resources, and scoped tool/API tokens.
- CI checks and review must complete before merge; merges have an explicit approval policy.
- Do not mark steps that require real Docker/provider runtime as passed when tooling is unavailable. Report the untested gate and its exact command instead.
