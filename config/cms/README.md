# CMS example (forge/cms-example)

A seeded demo project that exercises the whole software loop on the local stack: backlog issue,
`@forge-worker` mention, pull request, CI in Gitea Actions, and a deploy that publishes the site
at `https://cms.forge.localhost:8443`. It is an academic exercise; the content is placeholder text.

Seed modules: `scripts/seed/cms.sh` (repo, labels, backlog, webhooks; Gitea only) and `scripts/seed/cms-deploy.sh` (deployer bot, Dockhand stack, proxy access; skipped with `FORGE_ENABLE_CD=0`), both run in `scripts/seed.sh services` after Dockhand. Template:
`seed/templates/cms-example/` and `seed/templates/cms-example.backlog.json`. Smoke tests:
`tests/smoke/cms/` and the CMS checks in `tests/smoke/seed/run.sh`; offline checks of the template
workflows: `tests/template/cms-example/static.sh`.

## How a change reaches the site

```
issue (label agent-ready, mentions @forge-worker)
  -> branch + pull request
  -> Gitea Actions "ci" on the forge-host runner: Hugo build with --panicOnWarning
  -> merge to main
  -> Gitea push webhook (signed) -> Dockhand git stack "cms-example"
  -> Dockhand redeploys deploy/compose.yaml through the socket proxy:
       fetch (clone main with a read-only token) -> build (Hugo) -> web (nginx, container cms-site)
  -> Traefik file route cms.forge.localhost -> http://cms-site:80
```

## What the seed creates (only when absent, so edits are never overwritten)

| Object | Detail |
|---|---|
| Repo | `forge/cms-example`: Hugo site, Decap CMS admin, `deploy/compose.yaml`, CI workflow, `.forge/agents.yaml` |
| Labels | `type/*`, `priority/*`, `status/*` (exclusive scopes; they stand in for board columns, Gitea has no projects API) and `agent-ready` |
| Backlog | 12 issues in 2 milestones; 4 are `agent-ready`, assigned to `forge-worker` and mention `@forge-worker` |
| Mention webhook | to `http://forge-dispatcher:8080/hooks/gitea`, **inactive**: the dispatcher does not exist yet (`docs/contracts/forge-events.md`) |
| OAuth2 app | `decap-cms-example` (public client, PKCE) for the CMS login |
| Bot | `forge-deployer` with a read-only token (`.runtime/secrets/cms/deploy_token`), team `deployers` |
| Dockhand | credential `forge-deployer-cms` and the git stack `cms-example` (env `DEPLOY_TOKEN`, webhook secret, force redeploy) |
| Deploy webhook | Gitea push on `main` -> `http://dockhand:3000/api/git/stacks/<id>/webhook`, HMAC-signed |

Secrets live under `.runtime/secrets/cms/` (mode 600) and are never printed.

## Boundaries

- **Docker access.** Deploying needs write access on the socket proxy (`DOCKHAND_PROXY_POST`, `_DELETE`, `_ALLOW_*`), which is effectively host-level power for Dockhand. Dockhand stays behind Authelia (forge-admins) on a private network that agents and runners cannot reach. `BUILD` and `EXEC` stay off. Set `FORGE_ENABLE_CD=0` in `.env` to seed the repo and backlog without the deploy wiring.
- **No Dockhand route for CI.** The runner never talks to Dockhand; Gitea does, over the internal network. Traefik exposes nothing new of Dockhand.
- **CI is advisory.** The push webhook fires for every push to `main`, so CI does not gate the deploy by itself. Protect `main` in Gitea and require the `ci` check on pull requests to make it a gate.
- **Agents.** A mention is a signal, not permission. `.forge/agents.yaml` is the contract the future dispatcher will read; agents may not change `.forge/`, `.gitea/workflows/` or `deploy/`.

## First run

```bash
just sandbox          # stack, certificates and all seeds (the first deploy pulls images)
```

1. Open `https://git.forge.localhost:8443/forge/cms-example/issues` (admin / adminadmin) and read the backlog.
2. Open `https://cms.forge.localhost:8443` for the live site.
3. Change `content/posts/welcome.md` on a branch, open a pull request, watch `ci` pass, merge, and reload the site: the footer shows the new commit.
4. Open `https://cms.forge.localhost:8443/admin/` (Authelia, then Sign in with Gitea) to edit through Decap.

## Validation

`bash tests/smoke/cms/static.sh` (offline), `bash tests/smoke/cms/test-route.sh` and `test-deploy.sh` (stack up and seeded), `just test`.

## Unverified notes

- Decap's Gitea backend over the local mkcert host (OAuth PKCE and cross-origin API calls) has not been exercised end to end; Gitea CORS is enabled for `https://cms.forge.localhost` only.
- The Dockhand request fields were read from the installed Dockhand v1.0.60 build, not from published API documentation; re-check them when bumping the pin.
- The seed creates the repo once. To pick up later template changes, delete `forge/cms-example` (and the Dockhand stack) and re-run `scripts/seed.sh services`.
