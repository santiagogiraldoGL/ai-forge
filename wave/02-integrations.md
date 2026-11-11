# Wave 02 — Integrations

**Status:** planned  
**Prerequisite:** Wave 01 gate validated.  
**Goal:** connect existing services through authenticated, tested interfaces.

| Task | Exclusive ownership | Deliverable |
|---|---|---|
| W02-A Identity | `config/identity/integration/**`, `tests/integration/identity/**` | Protected UI routing, LLDAP users/groups, Authelia policies, TLS trust notes |
| W02-B SCM | `config/gitea/integration/**`, `tests/integration/scm/**` | Gitea bootstrap, webhooks, MCP credentials and runner Actions workflow |
| W02-C Agent runtime | `config/agents/integration/**`, `tests/integration/agents/**` | OpenCode API reachability, Claude credentials injection, sandbox/Gitea connectivity |
| W02-D Knowledge | `config/knowledge/integration/**`, `tests/integration/knowledge/**` | Read-only documentation snapshots for PageIndex, Obsidian MCP access and vault permissions |
| W02-E Observability | `config/observability/integration/**`, `tests/integration/observability/**` | Logs/metrics routing, agent correlation IDs, Grafana/Dozzle service visibility |

Cross-service contracts are frozen by the lead before tasks begin. Implementation remains scoped to these disjoint path sets. Any shared Compose or Just updates occur in a separate, serial integration pass.

## Integration gate

Run a protected-UI smoke test, MCP invocation, Gitea issue/PR + runner test, OpenCode API repo access, knowledge read/write permissions and log correlation. Record results in `wave/evidence/W02-GATE.md`.

**Complete when:** an authenticated agent can read a Gitea issue, clone the repo, read project documentation, and execute a CI-validated test change while operators see correlated logs.
