# Terraform Docker infrastructure (W00-B)

Provisions the Docker primitives frozen in `docs/contracts/platform.md`.
Compose consumes them as `external: true`; only Terraform creates them.

## Resources

| Kind | Names |
|---|---|
| Networks | `ai-forge-edge`, `ai-forge-app`, `ai-forge-exec` (bridge) |
| Volumes | `ai-forge-projects`, `ai-forge-vault`, `ai-forge-gitea`, `ai-forge-postgres`, `ai-forge-grafana`, `ai-forge-loki`, `ai-forge-dockhand` |

Every resource carries labels `ai-forge.managed-by=terraform` and
`ai-forge.project=ai-forge`. Nothing else on the Docker host is read or changed.

Outputs `network_names` and `volume_names` are maps keyed by role
(for example `terraform output -json volume_names`).

## Assumptions

- Terraform `>= 1.5.0`; provider `kreuzwerker/docker` `~> 3.0` (lock file `.terraform.lock.hcl` is committed).
- Local state at `infra/terraform/terraform.tfstate` (git-ignored, as are `.terraform/`, plans and `*.tfvars`).
- `ai-forge-app` is not `internal` by default; set `-var app_network_internal=true` to cut outbound access.

## Docker host

The provider uses `DOCKER_HOST` (and `DOCKER_CERT_PATH` for TLS) from the environment,
or `-var docker_host=...`. Never commit hosts with credentials.

## Commands

```bash
terraform -chdir=infra/terraform fmt -check -recursive
terraform -chdir=infra/terraform init -backend=false   # no backend block exists; local state is used
terraform -chdir=infra/terraform validate
terraform -chdir=infra/terraform plan
terraform -chdir=infra/terraform apply       # idempotent; re-run plan shows no changes
terraform -chdir=infra/terraform plan -destroy   # safe preview; lists only ai-forge-* resources
```

## Cleanup and state

`terraform destroy` removes the volumes and therefore their data. Always review
`plan -destroy` first and back up volumes you care about. Networks cannot be destroyed
while containers are attached; run `docker compose down` first. Losing the state file
means resources must be imported or removed by hand (`docker network rm` / `docker volume rm`
for `ai-forge-*` only).
