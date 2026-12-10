# cms-example

Seed repository of the AI forge: a Hugo site edited with Decap CMS, planned in Gitea issues,
checked by Gitea Actions and published locally through Dockhand and Traefik. It is an academic
exercise; nothing here is production content.

| Piece | Where |
|---|---|
| Site | `content/`, `layouts/`, `hugo.toml` |
| CMS | `static/admin/` (served at `/admin/`, behind Authelia) |
| Agent mentions | `.forge/agents.yaml` |
| Publishing stack | `deploy/compose.yaml` |
| Backlog | the issues of this repository |

Live site: `https://cms.forge.localhost:8443/`. How to contribute: see `CONTRIBUTING.md`.

This repository is created by `scripts/seed.sh services` in the forge repository. The seed only
creates it when it is absent, so edits made here are never overwritten.
