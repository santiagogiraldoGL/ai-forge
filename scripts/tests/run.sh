#!/usr/bin/env bash
# Self-tests for the operator scripts. Uses a scratch root and fake docker/terraform
# shims, so it never touches the host Docker daemon or real Terraform state.
set -uo pipefail

SOURCE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

passed=0; failed=0
check() { # description, shell expression evaluated in the current shell
  local description="$1" expression="$2"
  if eval "$expression"; then passed=$((passed + 1)); echo "ok   - ${description}"; else failed=$((failed + 1)); echo "FAIL - ${description}"; fi
}

new_root() { # creates a scratch repo with scripts and shims; prints its path
  local root="${SCRATCH}/root-$1"
  mkdir -p "$root/scripts" "$root/infra/compose" "$root/shim"
  cp "$SOURCE_ROOT"/scripts/*.sh "$root/scripts/"
  printf '.env\n.runtime/\nbackups/\n' > "$root/.gitignore"
  git -C "$root" init -q
  cat > "$root/shim/docker" <<'SHIM'
#!/usr/bin/env bash
echo "docker $*" >> "${FAKE_LOG}"
case "$1 $2" in
  "compose version"|"info ") exit 0 ;;
  "network inspect"|"volume inspect") case " ${FAKE_RESOURCES:-} " in *" $3 "*) exit 0 ;; *) exit 1 ;; esac ;;
esac
exit 0
SHIM
  printf '#!/usr/bin/env bash\necho "terraform $*" >> "${FAKE_LOG}"\n' > "$root/shim/terraform"
  printf '#!/usr/bin/env bash\necho "just $*" >> "${FAKE_LOG}"\n' > "$root/shim/just"   # tests must not need a host-installed just
  chmod +x "$root/shim/docker" "$root/shim/terraform" "$root/shim/just"
  echo "$root"
}

run_in() { # root, script, args... ; sets OUTPUT and STATUS
  local root="$1" script="$2"; shift 2
  OUTPUT="$(FORGE_ROOT="$root" FAKE_LOG="$root/fake.log" PATH="$root/shim:$PATH" bash "$root/scripts/$script" "$@" 2>&1)"
  STATUS=$?
}

# init: missing template, create, idempotent
root="$(new_root init)"
run_in "$root" init.sh
check "init fails with actionable error when .env.example is missing" 'test "$STATUS" -ne 0 -a -z "$(echo "$OUTPUT" | grep -v '\''W00-C'\'' | grep ERROR)"'
printf 'FORGE_HTTP_PORT=8080\nSECRET_PLACEHOLDER=change-me\n' > "$root/.env.example"
run_in "$root" init.sh
check "init creates .env from template" 'test "$STATUS" -eq 0 -a -f "$root/.env"'
check "init sets .env mode 600" 'test "$(stat -c %a "$root/.env" 2>/dev/null || stat -f %Lp "$root/.env")" = "600"'
echo "EXTRA=keep-me" >> "$root/.env"
run_in "$root" init.sh
check "init rerun succeeds and does not overwrite .env" 'grep -q EXTRA=keep-me "$root/.env"'
check ".env is not tracked or stageable" 'test -z "$(git -C "$root" add -A --dry-run | grep -F '\''.env'\'' | grep -v '\''.env.example'\'')"'
printf 'FORGE_DATA_DIR=relative/path\n' > "$root/.env"
run_in "$root" init.sh
check "init rejects relative FORGE_DATA_DIR" 'test "$STATUS" -ne 0'
printf 'FORGE_DATA_DIR=/proc/nonexistent/forge-data\n' > "$root/.env"
run_in "$root" init.sh
check "init warns but succeeds when FORGE_DATA_DIR cannot be created" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -q "cannot create FORGE_DATA_DIR"'

# compose file ordering and absence handling
root="$(new_root compose)"
printf 'X=1\n' > "$root/.env"
run_in "$root" up.sh
check "up fails clearly when compose.yaml is absent" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q W00-C'
touch "$root/infra/compose/compose.yaml" "$root/infra/compose/compose.obs.yaml" "$root/infra/compose/compose.identity.yaml"
run_in "$root" up.sh
check "up fails with provision hint when resources are missing" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q '\''just provision'\'''
export_resources="ai-forge-edge ai-forge-app ai-forge-exec ai-forge-projects ai-forge-vault ai-forge-gitea ai-forge-postgres ai-forge-grafana ai-forge-loki ai-forge-dockhand"
FAKE_RESOURCES="$export_resources" run_in "$root" up.sh
order="$(grep 'compose' "$root/fake.log" | grep ' up ' | grep -o 'compose[.a-z]*yaml' | tr '\n' ' ')"
check "up uses base then sorted overlays" 'test "$order" = "compose.yaml compose.identity.yaml compose.obs.yaml "'
check "up uses project name ai-forge" 'grep -q -- '\''--project-name ai-forge'\'' "$root/fake.log"'

# down never removes volumes
: > "$root/fake.log"
run_in "$root" down.sh
check "down succeeds" 'test "$STATUS" -eq 0'
check "down does not pass volume removal flags" 'test -z "$(grep -E '\'' (-v|--volumes)( |$)'\'' "$root/fake.log")"'
run_in "$root" down.sh -v
check "down rejects arguments" 'test "$STATUS" -ne 0'

# env file required
rm "$root/.env"
run_in "$root" up.sh
check "up requires .env with init hint" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q '\''just init'\'''

# plan/provision: missing terraform config
run_in "$root" plan.sh
check "plan fails clearly when terraform config is absent" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q W00-B'
mkdir -p "$root/infra/terraform"; touch "$root/infra/terraform/main.tf"
run_in "$root" provision.sh --destroy
check "provision rejects option-like arguments" 'test "$STATUS" -ne 0'

# bootstrap and doctor are honest
printf 'X=1\n' > "$root/.env"
run_in "$root" bootstrap.sh
check "bootstrap reports NOT IMPLEMENTED and zero steps" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -q '\''NOT IMPLEMENTED'\'' && echo "$OUTPUT" | grep -q '\''0 steps'\'''
run_in "$root" doctor.sh
check "doctor fails when networks/volumes are missing" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q '\''FAIL     network ai-forge-edge'\'''
FAKE_RESOURCES="$export_resources" run_in "$root" doctor.sh
check "doctor shows service checks as PENDING, never PASS" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -q '\''PENDING  Gitea'\'' && ! echo "$OUTPUT" | grep -q '\''PASS     Gitea'\'''

# backup reports availability
FAKE_RESOURCES="ai-forge-vault" run_in "$root" backup.sh
check "backup lists available and skipped modules" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -q '\''Available persistence modules: ai-forge-vault'\'' && echo "$OUTPUT" | grep -q '\''Not available'\'''
check "backup output stays under backups/" 'test -d "$root/backups"'
run_in "$root" backup.sh
check "backup with no volumes fails with provision hint" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q '\''just provision'\'''

# login: signs the claude-api container in with `claude auth login`. A dedicated shim answers the
# three Docker questions the script asks (which container, which mounts, exec) and logs the exec.
root="$(new_root login)"
printf 'X=1\n' > "$root/.env"
touch "$root/infra/compose/compose.yaml"
cat > "$root/shim/docker" <<'SHIM'
#!/usr/bin/env bash
echo "docker $*" >> "${FAKE_LOG}"
case "$1" in
  info) exit 0 ;;
  compose)
    case " $* " in
      *" version "*) exit 0 ;;
      *" ps "*) [ "${FAKE_RUNNING:-0}" = 1 ] && echo "fakecid123"; exit 0 ;;
    esac ;;
  inspect) echo "${FAKE_MOUNTS:-/projects /workspaces}"; exit 0 ;;
  exec) echo "fake exec output"; exit 0 ;;
esac
exit 0
SHIM
chmod +x "$root/shim/docker"
run_in "$root" login.sh
check "login fails with a 'just up' hint when claude-api is not running" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q "just up"'
FAKE_RUNNING=1 run_in "$root" login.sh status
check "login status fails with a 'just up' hint when the login mount is missing" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q "just up" && echo "$OUTPUT" | grep -qi "mount"'
FAKE_RUNNING=1 FAKE_MOUNTS="/projects /home/agent/.claude" run_in "$root" login.sh
check "login refuses to run without an interactive terminal" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -qi "terminal"'
check "login without a terminal never reaches docker exec" '! grep -q "docker exec" "$root/fake.log"'
: > "$root/fake.log"
FAKE_RUNNING=1 FAKE_MOUNTS="/projects /home/agent/.claude" run_in "$root" login.sh status
check "login status runs claude auth status in the claude-api container" 'test "$STATUS" -eq 0 && grep -q "docker exec .*fakecid123 claude auth status" "$root/fake.log"'
check "login status also reports the API view (llm_configured)" 'grep -q "healthz" "$root/fake.log"'
: > "$root/fake.log"
FAKE_RUNNING=1 FAKE_MOUNTS="/projects /home/agent/.claude" run_in "$root" login.sh logout
check "login logout runs claude auth logout in the claude-api container" 'test "$STATUS" -eq 0 && grep -q "docker exec .*fakecid123 claude auth logout" "$root/fake.log"'
FAKE_RUNNING=1 run_in "$root" login.sh bogus
check "login rejects an unknown action" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -qi "usage"'
check "login script invokes claude auth login for the interactive path" 'grep -q "claude auth login" "$root/scripts/login.sh"'

# login openchamber: the OpenChamber container has no claude CLI, so the login runs in a one-off
# claude-agent container against .runtime/openchamber/claude. Status only looks at that directory.
run_in "$root" login.sh openchamber status
check "login openchamber status reports not signed in when there is no credentials file" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -qi "not signed in"'
mkdir -p "$root/.runtime/openchamber/claude" && printf "{}" > "$root/.runtime/openchamber/claude/.credentials.json"
run_in "$root" login.sh openchamber status
check "login openchamber status reports signed in once the credentials file exists" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -qi "signed in" && ! echo "$OUTPUT" | grep -qi "not signed in"'
check "login openchamber status never prints the credentials" '! echo "$OUTPUT" | grep -q "{}"'
rm -f "$root/.runtime/openchamber/claude/.credentials.json"
: > "$root/fake.log"
run_in "$root" login.sh openchamber
check "login openchamber refuses to run without an interactive terminal" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -qi "terminal" && ! grep -q "docker run" "$root/fake.log"'
check "login openchamber runs the claude-agent image as uid 1000 against the openchamber login directory" 'grep -q -- "--user 1000:1000" "$root/scripts/login.sh" && grep -q "runtime/openchamber/claude" "$root/scripts/login.sh" && grep -q "ai-forge/claude-agent" "$root/scripts/login.sh"'
run_in "$root" login.sh openchamber bogus
check "login openchamber rejects an unknown sub-action" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -qi "usage"'

# The one-shot bootstrap is `just sandbox` (scripts/sandbox.sh); the old name is gone everywhere.
old_name="work""shop"
check "scripts/sandbox.sh exists and the old script is gone" 'test -f "$SOURCE_ROOT/scripts/sandbox.sh" && ! test -e "$SOURCE_ROOT/scripts/${old_name}.sh"'
check "Justfile has a sandbox recipe and no old recipe" 'grep -q "^sandbox \*args:" "$SOURCE_ROOT/Justfile" && ! grep -qi "$old_name" "$SOURCE_ROOT/Justfile"'
check "no tracked file mentions the old name" '! git -C "$SOURCE_ROOT" grep -qi "$old_name" -- . '\'':!wave'\'' '\'':!PLAN.md'\'''

# sandbox: it must use the same compose file list as `just up` (every compose.<domain>.yaml overlay),
# must not touch git unless asked (--pull), and must not redefine the shared helpers.
root="$(new_root sandbox)"
mkdir -p "$root/.runtime"
touch "$root/infra/compose/compose.yaml" "$root/infra/compose/compose.openchamber.yaml" "$root/infra/compose/compose.zzz-new.yaml"
printf 'FORGE_DATA_DIR=%s/data\n' "$root" > "$root/.env"
run_in "$root" sandbox.sh --non-interactive --no-up --no-build --data-dir "$root/data"
check "sandbox validates the compose config with every overlay, including new modules" 'grep -q "compose.openchamber.yaml" "$root/fake.log" && grep -q "compose.zzz-new.yaml" "$root/fake.log"'
check "sandbox does not run git pull by default" 'test "$STATUS" -eq 0 && ! echo "$OUTPUT" | grep -q "Pull latest main"'
run_in "$root" sandbox.sh --non-interactive --no-up --no-build --pull --data-dir "$root/data"
check "sandbox --pull pulls main and aborts when the pull fails" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q "git pull failed"'
check "sandbox has no hardcoded compose file list" '! grep -q "infra/compose/compose\.[a-z]*\.yaml" "$root/scripts/sandbox.sh"'
check "sandbox reuses the shared die/env_value helpers instead of redefining them" '! grep -qE "^(die|env_value)\(\)" "$root/scripts/sandbox.sh" && grep -q "/lib.sh" "$root/scripts/sandbox.sh"'

# smoke: runs tests/smoke/<module>/*.sh (never lib.sh), optionally for named modules only.
root="$(new_root smoke)"
mkdir -p "$root/tests/smoke/good" "$root/tests/smoke/bad"
printf 'echo RAN-GOOD\n' > "$root/tests/smoke/good/one.sh"
printf 'echo RAN-LIB\n' > "$root/tests/smoke/good/lib.sh"
printf 'echo RAN-BAD\nexit 1\n' > "$root/tests/smoke/bad/two.sh"
run_in "$root" smoke.sh
check "smoke runs every module, skips lib.sh and fails when a script fails" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q RAN-GOOD && echo "$OUTPUT" | grep -q RAN-BAD && ! echo "$OUTPUT" | grep -q RAN-LIB'
check "smoke names the failing script in its summary" 'echo "$OUTPUT" | grep -q "FAILED.*tests/smoke/bad/two.sh"'
run_in "$root" smoke.sh good
check "smoke <module> runs only that module and passes" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -q RAN-GOOD && ! echo "$OUTPUT" | grep -q RAN-BAD'
run_in "$root" smoke.sh nosuchmodule
check "smoke rejects an unknown module" 'test "$STATUS" -eq 2 && echo "$OUTPUT" | grep -qi "unknown module"'
check "sandbox delegates its smoke step to scripts/smoke.sh" 'grep -q "scripts/smoke.sh" "$SOURCE_ROOT/scripts/sandbox.sh"'
check "Justfile has a smoke recipe" 'grep -q "^smoke \*modules:" "$SOURCE_ROOT/Justfile"'

# secrets: every config/<module>/scripts/generate-secrets.sh runs, discovered by convention, so a new
# module needs no edit here or in the sandbox. A failing module is reported but does not stop the rest.
root="$(new_root secrets)"
for module in alpha beta; do
  mkdir -p "$root/config/$module/scripts"
  printf 'echo RAN-%s\n' "$module" > "$root/config/$module/scripts/generate-secrets.sh"
done
mkdir -p "$root/config/broken/scripts" "$root/config/nosecrets/scripts"
printf 'echo RAN-broken\nexit 3\n' > "$root/config/broken/scripts/generate-secrets.sh"
printf 'echo RAN-nosecrets\n' > "$root/config/nosecrets/scripts/other.sh"
run_in "$root" secrets.sh
check "secrets runs every module's generate-secrets.sh and ignores other scripts" 'echo "$OUTPUT" | grep -q RAN-alpha && echo "$OUTPUT" | grep -q RAN-beta && ! echo "$OUTPUT" | grep -q RAN-nosecrets'
check "secrets runs the remaining modules after one fails and exits non-zero naming it" 'test "$STATUS" -ne 0 && echo "$OUTPUT" | grep -q RAN-beta && echo "$OUTPUT" | grep -q "FAILED.*broken"'
run_in "$root" secrets.sh alpha
check "secrets <module> runs only that module" 'test "$STATUS" -eq 0 && echo "$OUTPUT" | grep -q RAN-alpha && ! echo "$OUTPUT" | grep -q RAN-beta'
run_in "$root" secrets.sh nosuchmodule
check "secrets rejects an unknown module" 'test "$STATUS" -eq 2 && echo "$OUTPUT" | grep -qi "unknown module"'
check "sandbox discovers secrets scripts through scripts/secrets.sh, not a hand-kept list" 'grep -q "scripts/secrets.sh" "$SOURCE_ROOT/scripts/sandbox.sh" && ! grep -q "generate-secrets.sh" "$SOURCE_ROOT/scripts/sandbox.sh"'
check "Justfile has a secrets recipe" 'grep -q "^secrets \*modules:" "$SOURCE_ROOT/Justfile"'

# seed structure: the CMS seed is split into content (cms.sh: Gitea only) and publishing
# (cms-deploy.sh: deployer, Dockhand, proxy), and seed.sh lists the services phase once.
cms_seed="$SOURCE_ROOT/scripts/seed/cms.sh"; cms_deploy_seed="$SOURCE_ROOT/scripts/seed/cms-deploy.sh"
check "cms-deploy.sh holds the publishing path (proxy write access, Dockhand stack, deploy webhook)" 'grep -q "^cms_enable_proxy_write_access()" "$cms_deploy_seed" && grep -q "^cms_ensure_dockhand_stack()" "$cms_deploy_seed" && grep -q "^seed_cms_deploy()" "$cms_deploy_seed"'
check "cms.sh only talks to Gitea: no Dockhand, no proxy, no deploy code" '! grep -qi "dockhand\|proxy\|forge_compose" "$cms_seed" && ! grep -q "^cms_ensure_deployer()" "$cms_seed"'
check "seed.sh runs the services phase from one function used by both services and all" 'test "$(grep -c "^ *seed_cms_deploy$" "$SOURCE_ROOT/scripts/seed.sh")" -eq 1 && grep -q "^seed_services()" "$SOURCE_ROOT/scripts/seed.sh"'

# gitea_ensure_token must keep a working token. A token that lacks the read:user scope (the CMS
# deployer's read:repository one) cannot call GET /user, so it must be validated on another path;
# otherwise every seed run revokes it and Dockhand's stored copy goes stale.
root="$(new_root ensure-token)"
printf 'FORGE_DATA_DIR=%s/data\n' "$root" > "$root/.env"
mkdir -p "$root/scripts/seed" "$root/.runtime"
cp "$SOURCE_ROOT"/scripts/seed/lib.sh "$SOURCE_ROOT"/scripts/seed/gitea.sh "$root/scripts/seed/"
printf 'existing-token' > "$root/.runtime/deploy_token"
ensure_token_calls() { # check_path_arg ; prints the API paths gitea_ensure_token validated with
  ( FORGE_ROOT="$root" . "$root/scripts/seed/gitea.sh"
    gitea_token() { echo "validated ${2} ${3}"; if [ "$3" = "/user" ]; then GITEA_STATUS=403; GITEA_BODY='{}'; else GITEA_STATUS=200; GITEA_BODY='{"name":"cms-example"}'; fi; }
    gitea_basic() { echo "revoked"; }
    GITEA_CID=fakecid
    docker() { echo "generated"; echo newtoken; }
    gitea_ensure_token forge-deployer /dev/null cms-deploy-seed read:repository "$root/.runtime/deploy_token" 600 ${1:+"$1"} ) 2>&1
}
default_run="$(ensure_token_calls)"
check "a token without read:user is revoked when only GET /user is tried (the old behavior this guards)" 'echo "$default_run" | grep -q revoked'
printf 'existing-token' > "$root/.runtime/deploy_token"   # the run above replaced it, as the old code did
repo_run="$(ensure_token_calls /repos/forge/cms-example)"
check "gitea_ensure_token keeps a token that is valid on the given check path" 'echo "$repo_run" | grep -q "validated GET /repos/forge/cms-example" && ! echo "$repo_run" | grep -q "revoked\|generated" && test "$(cat "$root/.runtime/deploy_token")" = "existing-token"'
check "the CMS deployer token is validated on the repo it reads, not on /user" 'grep -q "gitea_ensure_token forge-deployer .*CMS_REPO_API" "$SOURCE_ROOT/scripts/seed/cms-deploy.sh"'

# CI: the repo's own checks run on every pull request and on main.
ci_workflow="$SOURCE_ROOT/.github/workflows/ci.yaml"
check "CI workflow runs on pull requests and pushes to main" 'grep -q "pull_request" "$ci_workflow" && grep -q "branches: \[main\]" "$ci_workflow"'
check "CI workflow runs the operator self-tests and shellcheck at error severity" 'grep -q "scripts/tests/run.sh" "$ci_workflow" && grep -q "shellcheck --severity=error" "$ci_workflow"'
check "no heredoc delimiter that a body line starts with (shellcheck SC1122)" '! grep -q "<<NEXT$" "$SOURCE_ROOT/scripts/certs.sh"'

echo "passed=${passed} failed=${failed}"
[ "$failed" -eq 0 ]
