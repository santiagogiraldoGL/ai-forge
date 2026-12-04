# Agent policies

Mounted read-only into the agent containers at `/etc/forge-agents/policies`.

| File | Consumer | Purpose |
|---|---|---|
| `roles.json` | `claude-api` run API | Role allowlist. Per role: Claude tools allowed, turn cap, wall-clock timeout, budget cap in USD. A caller may only lower `max_turns`. |
| `claude-settings.json` | Claude Code (also mounted as `/etc/claude-code/managed-settings.json`, which outranks any settings found in a cloned repository) | `dontAsk` permission mode plus deny rules: secrets, network tools, Docker, force pushes and pushes to `main`/`master`. |

OpenCode's equivalent policy is the `permission` block in `config/agents/opencode/opencode.json` and the per-agent `permission` frontmatter in `agents/definitions/*.md`.

Both runtimes are default-deny: a tool or command that is not allowed is refused, never prompted (a headless run cannot answer a prompt). Policy changes take effect when the containers restart.
