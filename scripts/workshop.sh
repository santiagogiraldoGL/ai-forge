#!/usr/bin/env bash
# Workshop bootstrap: takes a fresh checkout to a running, seeded Agentic Forge stack.
#   just workshop --non-interactive --generate-passwords --data-dir "$HOME/ai-forge-data"
#   (or: bash scripts/workshop.sh --help)
# It writes .env values (mode 600), generates Docker secrets, starts LLDAP, seeds identity,
# brings up the whole stack, seeds Gitea/Dockhand/Grafana, registers the runner and runs the
# smoke tests. Safe to re-run.
# It never edits .env.example. Output is also written to .runtime/workshop-<UTC timestamp>.log.
# Logins (username/password pairs, deliberately weak: throwaway local exercise stack, every service is
# published on 127.0.0.1 only) and the random API tokens are saved to .runtime/seed-summary.txt and
# printed on the terminal at the end (exercise repo: not written to the log file).
# .runtime/ is git-ignored.
set -uo pipefail

############################ SETTINGS (fill out) ############################
# Leave these empty to be prompted (values already in .env are reused without asking).
FORGE_DATA_DIR="${FORGE_DATA_DIR:-}"                 # prompted if empty; default suggestion ~/ai-forge-data
GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-}" # default `admin` (weak on purpose, 127.0.0.1 only)
DOCKHAND_ENCRYPTION_KEY="${DOCKHAND_ENCRYPTION_KEY:-}" # leave empty to auto-generate (openssl rand -base64 32: Dockhand needs base64 of 32 bytes)

# Extra variables the agents/SCM/identity modules asked for. Add NAME=value lines here.
# Check each module's "Required environment variables" section:
#   grep -n -A12 -i "required environment variables" config/*/README.md
EXTRA_ENV=(
  # "FORGE_SCM_UID=1000"
  # "GITEA_RUNNER_NAME=forge-runner"
)

RUN_BUILD=1            # 1 = docker compose build (agents images are built locally)
RUN_UP=1               # 1 = just up
REGISTER_RUNNER=1      # 1 = seed Gitea and register the runner (scripts/seed.sh services)
#############################################################################

usage() {
  cat <<'USAGE'
Usage: bash scripts/workshop.sh [options]

  --data-dir PATH             absolute FORGE_DATA_DIR (default: reuse .env, else ask)
  --grafana-password-file F   read the Grafana admin password from file F (first line)
  --generate-passwords        accepted for compatibility; human logins are fixed (username = password,
                              LLDAP admin adminadmin) so nothing is generated for them. API tokens and
                              internal service secrets are always random.
  --set NAME=VALUE            extra .env variable; repeatable
  --env-file F                file of NAME=VALUE lines to load as extra .env variables
  --no-build                  skip `docker compose build`
  --no-up                     validate only: skip `just up`, health wait and runner registration
  --no-runner                 skip Gitea runner registration
  --non-interactive           never prompt; abort if a required value is missing
  -h, --help                  show this help

Environment variables FORGE_DATA_DIR, GRAFANA_ADMIN_PASSWORD (default: admin), DOCKHAND_ENCRYPTION_KEY
are also honoured. Avoid passing passwords with --set or on the command line: they show up
in the process list and shell history. Use --grafana-password-file, --generate-passwords,
or environment variables instead.
USAGE
}
GENERATE_PASSWORDS=0
NON_INTERACTIVE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --data-dir) [[ $# -ge 2 ]] || { echo "--data-dir needs a value" >&2; exit 2; }; FORGE_DATA_DIR="$2"; shift 2 ;;
    --grafana-password-file)
      [[ $# -ge 2 && -r "$2" ]] || { echo "--grafana-password-file needs a readable file" >&2; exit 2; }
      IFS= read -r GRAFANA_ADMIN_PASSWORD < "$2" || true; shift 2 ;;
    --generate-passwords) GENERATE_PASSWORDS=1; shift ;;
    --set)
      [[ $# -ge 2 && "$2" == [A-Za-z_]*=* ]] || { echo "--set needs NAME=VALUE" >&2; exit 2; }
      EXTRA_ENV+=("$2"); shift 2 ;;
    --env-file)
      [[ $# -ge 2 && -r "$2" ]] || { echo "--env-file needs a readable file" >&2; exit 2; }
      while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        [[ "$line" == [A-Za-z_]*=* ]] || { echo "bad line in $2 (expected NAME=VALUE)" >&2; exit 2; }
        EXTRA_ENV+=("$line")
      done < "$2"; shift 2 ;;
    --no-build) RUN_BUILD=0; shift ;;
    --no-up) RUN_UP=0; REGISTER_RUNNER=0; shift ;;
    --no-runner) REGISTER_RUNNER=0; shift ;;
    --non-interactive) NON_INTERACTIVE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$ROOT/.runtime/workshop-$STAMP.log"
exec 3>&1   # fd 3 = the original terminal; used to print logins without writing them to the log
exec > >(tee -a "$LOG") 2>&1

step() { printf '\n==== %s\n' "$*"; }
die() { echo "ABORT: $*" >&2; exit 1; }

ask() { # ask VAR "prompt" [default] : prompt only if VAR is empty
  local var="$1" prompt="$2" default="${3:-}" reply
  [[ -n "${!var}" ]] && return 0
  if [[ "$NON_INTERACTIVE" == 1 || ! -t 0 ]]; then
    if [[ -n "$default" && "$NON_INTERACTIVE" == 1 ]]; then printf -v "$var" '%s' "$default"; return 0; fi
    die "$var is not set and cannot be prompted (use --data-dir / env var / --non-interactive with a default)."
  fi
  if [[ -n "$default" ]]; then read -r -p "$prompt [$default]: " reply; reply="${reply:-$default}"; else read -r -p "$prompt: " reply; fi
  printf -v "$var" '%s' "$reply"
}
# Reuse a value already in .env before asking.
env_value() { [[ -f .env ]] && grep -m1 "^$1=" .env | cut -d= -f2-; }
[[ -n "$FORGE_DATA_DIR" ]] || FORGE_DATA_DIR="$(env_value FORGE_DATA_DIR)"
case "$FORGE_DATA_DIR" in /absolute/*|"") FORGE_DATA_DIR="" ;; esac   # ignore the template placeholder
ask FORGE_DATA_DIR "Absolute path for local Forge data (will be created)" "$HOME/ai-forge-data"
[[ "$FORGE_DATA_DIR" == /* ]] || die "FORGE_DATA_DIR must be an absolute path."
# Weak on purpose (throwaway local exercise stack, 127.0.0.1 only). The override
# (--grafana-password-file / GRAFANA_ADMIN_PASSWORD) wins; otherwise the login is admin/admin and an
# older random value in .env is replaced by set_env below.
GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-admin}"
if [[ "$GENERATE_PASSWORDS" == 1 ]]; then echo "--generate-passwords: human logins are fixed; API tokens and internal secrets are always random."; fi
git check-ignore -q .env || die ".env is not git-ignored; refusing to write secrets."
command -v openssl >/dev/null || die "openssl is required."

step "0. Pull latest main"
git pull --ff-only origin main || die "git pull failed (local changes on main?)."

step "1. Write required variables into .env (mode 600; .env.example untouched)"
[[ -f .env ]] || { just init || die "just init failed"; }
[[ -n "$DOCKHAND_ENCRYPTION_KEY" ]] || DOCKHAND_ENCRYPTION_KEY="$(openssl rand -base64 32)"
set_env() { # set_env NAME VALUE : replace or append NAME in .env without echoing the value
  local name="$1" value="$2" tmp
  tmp="$(mktemp "$ROOT/.runtime/envtmp.XXXXXX")"
  if grep -q "^${name}=" .env; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "${name}="* ]]; then printf '%s=%s\n' "$name" "$value"; else printf '%s\n' "$line"; fi
    done < .env > "$tmp"
  else
    cat .env > "$tmp"; printf '%s=%s\n' "$name" "$value" >> "$tmp"
  fi
  chmod 600 "$tmp"; mv "$tmp" .env; echo "set      $name"
}
# Keep an existing DOCKHAND key if .env already has one (changing it breaks stored data).
if grep -q '^DOCKHAND_ENCRYPTION_KEY=.\+' .env; then echo "kept     DOCKHAND_ENCRYPTION_KEY (already set)"; else set_env DOCKHAND_ENCRYPTION_KEY "$DOCKHAND_ENCRYPTION_KEY"; fi
set_env FORGE_DATA_DIR "$FORGE_DATA_DIR"
set_env GRAFANA_ADMIN_PASSWORD "$GRAFANA_ADMIN_PASSWORD"
for kv in "${EXTRA_ENV[@]:-}"; do [[ -n "$kv" ]] && set_env "${kv%%=*}" "${kv#*=}"; done

step "2. Data directories under FORGE_DATA_DIR"
mkdir -p "$FORGE_DATA_DIR"/identity/authelia "$FORGE_DATA_DIR"/identity/lldap "$FORGE_DATA_DIR"/scm/runner \
  "$FORGE_DATA_DIR"/knowledge/obsidian-config "$FORGE_DATA_DIR"/knowledge/pageindex \
  || die "cannot create data directories"
ls -ld "$FORGE_DATA_DIR"/*

step "3. Generate Docker secrets (.runtime/secrets/, idempotent)"
for s in config/identity/scripts/generate-secrets.sh config/gitea/scripts/generate-secrets.sh config/agents/scripts/generate-secrets.sh config/openchamber/scripts/generate-secrets.sh config/knowledge/scripts/generate-secrets.sh; do
  echo "-- $s"; bash "$s" || echo "WARN: $s exited non-zero"
done
echo "-- secret files (names and sizes only):"
find .runtime/secrets -type f -exec wc -c {} + 2>/dev/null | sed 's#^ *##'
echo "-- empty secret files (expected only: runner_registration_token, any LLM key placeholder):"
find .runtime/secrets -type f -empty

step "3b. Local TLS certificate (mkcert; scripts/certs.sh, idempotent, never runs 'mkcert -install')"
bash scripts/certs.sh || echo "WARN: scripts/certs.sh failed; Traefik falls back to its self-signed certificate (browser warning)."

set -a; . ./.env; set +a
FILES=()
for f in infra/compose/compose.yaml infra/compose/compose.identity.yaml infra/compose/compose.scm.yaml infra/compose/compose.agents.yaml \
         infra/compose/compose.knowledge.yaml infra/compose/compose.observability.yaml infra/compose/compose.management.yaml infra/compose/compose.dashboard.yaml; do
  [[ -f "$f" ]] && FILES+=(-f "$f")
done
DC=(docker compose -p ai-forge --env-file .env "${FILES[@]}")

step "4. Validate combined Compose config"
"${DC[@]}" config --quiet && echo "PASS compose config" || die "compose config failed; likely a missing variable (see message above)."

if [[ "$RUN_BUILD" == 1 ]]; then step "5. Build local images"; "${DC[@]}" build || die "build failed"; fi

if [[ "$RUN_UP" == 1 ]]; then
  # Authelia gates `just up` (depends_on service_healthy) and needs the LDAP bind user, so the
  # directory is seeded before the full stack starts.
  step "6. Phase 1: start lldap only, seed identity"
  "${DC[@]}" up -d lldap || die "could not start lldap"
  bash scripts/seed.sh identity || die "identity seed failed"

  step "7. Phase 2: just up"; just up || die "just up failed"
  step "8. Wait for health (up to 180s)"
  for i in $(seq 1 18); do
    # Services without a Docker healthcheck (e.g. loki) only need to be running; the runner stays
    # unhealthy until it is registered (phase 3), so it is excluded from the wait.
    bad="$("${DC[@]}" ps -a --format '{{.Service}}|{{.Health}}|{{.State}}' | awk -F'|' '$1!="runner" && ($3!="running" || ($2!="" && $2!="healthy")) {print $1" ("$2"/"$3")"}')"
    [[ -z "$bad" ]] && { echo "all services healthy/running"; break; }
    echo "waiting: $(echo "$bad" | tr '\n' ';')"; sleep 10
  done
fi

step "9. Status"
"${DC[@]}" ps
just doctor || true

if [[ "$REGISTER_RUNNER" == 1 ]]; then
  step "10. Phase 3: seed services (Gitea, runner registration, Dockhand, Grafana login, Obsidian web login removal)"
  bash scripts/seed.sh services || echo "WARN: services seed failed; fix the cause and re-run 'bash scripts/seed.sh services' (idempotent)"
fi

step "11. Smoke tests (all executable scripts under tests/smoke/<module>/, excluding lib.sh; includes tests/smoke/seed)"
rc_total=0
while IFS= read -r t; do
  echo "-- $t"; bash "$t"; rc=$?; echo "   exit=$rc"; [[ $rc -ne 0 ]] && rc_total=1
done < <(find tests/smoke -mindepth 2 -type f -name '*.sh' ! -name 'lib.sh' | sort)

step "DONE"
echo "Smoke result: $([[ $rc_total -eq 0 ]] && echo ALL PASSED || echo FAILURES - see above)"
bash scripts/seed.sh summary   # (re)writes the summary file and prints URLs and its path
# This is an exercise repo with fixed weak logins and random tokens: show them on the terminal (fd 3) so they
# are known. They go to the terminal only, not to the log file.
SUMMARY_FILE="${FORGE_RUNTIME_DIR:-$ROOT/.runtime}/seed-summary.txt"
if [[ -s "$SUMMARY_FILE" ]]; then
  {
    echo
    echo "==================== SEEDED LOGINS (exercise repo; also in $SUMMARY_FILE) ===================="
    cat "$SUMMARY_FILE"
    echo "=============================================================================================="
  } >&3
else
  echo "WARN: $SUMMARY_FILE is missing or empty; run 'bash scripts/seed.sh summary'."
fi
if ! bash scripts/certs.sh --check >&3 2>&1; then
  {
    echo
    echo "TRUST THE LOCAL CERTIFICATE (one time, run it yourself; it asks for your macOS password):"
    echo "    mkcert -install"
    echo "Then quit and reopen Brave (Cmd+Q). Until then the browser shows a certificate warning."
  } >&3
fi
echo "Log: $LOG (does not contain the logins)"
echo "To stop (keeps volumes/networks): just down"
