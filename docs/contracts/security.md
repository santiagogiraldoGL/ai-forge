# Agentic Forge Security Contract

## Credentials and identity

- Application secrets are stored in ignored local configuration or injected runtime secrets, not Git, logs or agent-readable project files.
- Gitea service identities are scoped: dispatcher reads issue/PR events, worker may push its own branches, reviewer may comment/review. Use distinct tokens when possible.
- All inbound Gitea webhooks require signature verification and deduplication before triggering work.
- Authelia/LLDAP protect user-facing UIs. Service-to-service MCP and HTTP requests use scoped credentials and private networks.

## Execution isolation

- Coding agents run with limited permissions, CPU/memory/time budgets, and per-run workspaces.
- Agent pods/containers never mount the host Docker socket, Docker credentials or Terraform state.
- Docker management access belongs to the dedicated Dockhand boundary and carefully scoped runner infrastructure; only an approved pipeline can request privileged execution.
- Read-only project documentation indexing and Obsidian MCP access are separately scoped. Do not expose untrusted repository content as trusted tool instructions.
- PRs require CI and review results, with an explicit approval policy before merge or deploy.

## Access and networking

- Docker networks distinguish edge, applications, execution. Publish only authenticated front-door endpoints to loopback by default.
- Service health endpoints are safe for unauthenticated local probes and contain no secret values.
- Persistence is backed up with controlled access, validation and documented restoration.

## Validation checklist

- [ ] Rootless/unprivileged worker execution verified.
- [ ] Agent cannot reach Docker host API or read management credentials.
- [ ] Gitea webhook rejects invalid signatures and duplicate delivery IDs.
- [ ] Secrets are absent from tracked files and generated logs.
- [ ] Authenticated UI routes and least-privilege service tokens are tested.
- [ ] Full issue-to-PR demo passes with manual approval protection.
