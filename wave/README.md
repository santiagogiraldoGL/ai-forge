# Execution waves

`PLAN.md` is the roadmap. Each `NN-*.md` records independent task ownership, parallelism and the integration gate. `tasks/` contains ready-to-delegate task briefs; `evidence/` stores validated commands/results and diff/commit references.

For every new implementation wave:

1. Freeze required interfaces in `docs/contracts/`.
2. Create a task brief with ID, assigned paths, prerequisites, outputs and validation.
3. Delegate non-overlapping tasks to distinct coding subagents/worktrees.
4. Collect reports; run a serial integration job if shared files need changes.
5. Verify the wave gate and add evidence before advancing `PLAN.md` status.

A task is not `validated` because its branch exists. The lead must inspect the change and verify its tests or explicitly mark the missing environmental check as `blocked`.
