# W00 Gate

**Status:** validated, with one documented gap
**Date:** 2026-12-04
**Host:** macOS, Docker Desktop daemon, Terraform 1.17.3, just 1.59.0

## Merged work

| Task | PR | Commit |
|---|---|---|
| W00-B Terraform networks/volumes | #2 | d1e2f30 |
| W00-C Compose base | #3 | a8ef732 |
| W00-D Justfile and scripts | #4 | b559470 |

## Commands run by the lead on the integrated `main`

| Command | Result |
|---|---|
| `just --list` | all ten contract recipes plus `default` listed |
| `just init` | tools OK; `.env` created from the template, mode 600; WARN: `FORGE_DATA_DIR` is still the template placeholder |
| `just plan` | Terraform fmt/validate pass; plan names only the ten `ai-forge-*` resources |
| `FORGE_AUTO_APPROVE=1 just provision` | 10 resources created (3 networks, 7 volumes) |
| `terraform plan -detailed-exitcode` | no differences (convergence) |
| `just up` | exits 1 with "no service selected": the base Compose file has no workloads until Wave 01 |
| `just doctor` | 19 passed, 0 failed, 6 pending; "service health is UNVERIFIED" |
| `just test` | script self-tests 23/23, Terraform fmt/validate and Compose config PASS; smoke/integration/e2e NOT IMPLEMENTED |
| `just backup` | 7 volume archives written under `backups/<UTC timestamp>/` (git-ignored) |

## Known gaps / follow-ups

- `.env.example` was not updated by W00-C: the agent was denied write access by permission settings, and the user chose to ship without it. The scaffold's existing template is in use. `FORGE_DATA_DIR` must be set to a writable absolute path in the local `.env` before Wave 01.
- `just up` cannot succeed until a Wave 01 overlay exists.
- The `just provision <addr>` error-message example uses `docker_network.edge`; the real address is `docker_network.forge["edge"]`.
- Volume and network names are hard-coded in `scripts/lib.sh` from `docs/contracts/platform.md`.
- A tar of a running PostgreSQL volume is crash-consistent only.
- Git remote `origin` is `gorillalogic/ai-forge`; the earlier personal copy `santiagogiraldoGL/ai-forge` still exists.
- `ai-forge-*` Docker resources remain provisioned on the host; `just down` does not remove them.
