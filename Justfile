# ai-forge operator interface. Run `just --list` for recipes.
# Recipes delegate to scripts/*.sh; see docs/contracts/platform.md for names.

set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments

# List available recipes
default:
    @just --list

# Check prerequisites, create ignored .env from template, prepare local paths (idempotent)
init:
    scripts/init.sh

# Format-check and validate Terraform, then preview changes (changes nothing)
plan:
    scripts/plan.sh

# Apply Terraform-managed Docker primitives; optional resource addresses are targeted
provision *targets:
    scripts/provision.sh "$@"

# Start the Compose service group (base file plus any compose.<domain>.yaml overlays)
up:
    scripts/up.sh

# Initialize integrations (Wave 00: placeholders only, reported as NOT IMPLEMENTED)
bootstrap:
    scripts/bootstrap.sh

# Check prerequisites and health; unimplemented service checks show as PENDING
doctor:
    scripts/doctor.sh

# Run script self-tests and available validations
test:
    scripts/test.sh

# Generate Docker secrets and state directories for every module (or name some: just secrets gitea)
secrets *modules:
    scripts/secrets.sh "$@"

# Run the smoke tests against the running stack (all modules, or name some: just smoke cms openchamber)
smoke *modules:
    scripts/smoke.sh "$@"

# Print recent logs for optional services (follow: FORGE_LOGS_FOLLOW=1 just logs gitea)
logs *services:
    scripts/logs.sh "$@"

# Sign the claude-api agents in with an OAuth account instead of an API key (also: status, logout, openchamber)
login *args:
    scripts/login.sh "$@"

# Archive available persistent volumes to backups/<timestamp>/
backup:
    scripts/backup.sh

# Stop services; volumes and networks are retained
down:
    scripts/down.sh

# One-shot bootstrap: secrets, stack, seed users/tokens/routes, smoke tests (see scripts/sandbox.sh --help)
sandbox *args:
    scripts/sandbox.sh "$@"
