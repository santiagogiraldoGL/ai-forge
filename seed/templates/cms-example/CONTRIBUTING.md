# Contributing

The loop is the same for people, the CMS and agents.

1. **Pick work from the backlog.** Issues carry labels: `type/*`, `priority/*` and `status/*`.
   `status/ready` → `status/in-progress` → `status/review` plays the role of a board.
2. **Branch.** Humans use `feature/<topic>`; agents use `work/<issue>-<topic>`.
3. **Open a pull request** that references the issue (`Closes #N`). CI checks the build.
4. **Review and merge** into `main`. The deploy workflow then publishes the site.

## Handing work to an agent

Add the `agent-ready` label to an issue and mention `@forge-worker` in the issue or a comment.
What a mention may do is defined in `.forge/agents.yaml`. Agents never change `.forge/`,
`.gitea/workflows/` or `deploy/`; those need a human pull request.

## Editing content

Open `https://cms.forge.localhost:8443/admin/`. Each save creates a pull request.
