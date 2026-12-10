#!/usr/bin/env bash
# Static checks of the CMS example template (seed/templates/cms-example). Offline: reads files only.
# Guards the constraints of the host-mode runner (Alpine, no node, no Docker): workflows must run on
# the forge-host label and use plain shell, never `uses:` actions (those need node).
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
template="$(cd "${here}/../../../seed/templates/cms-example" && pwd)"
workflows="${template}/.gitea/workflows"

passed=0; failed=0
check() { # description, command...
  local description="$1"; shift
  if "$@" >/dev/null 2>&1; then passed=$((passed + 1)); echo "ok   - ${description}"; else failed=$((failed + 1)); echo "FAIL - ${description}"; fi
}

every_job_runs_on_forge_host() {
  local file
  for file in "$workflows"/*.yaml; do
    [ "$(grep -c '^  [a-z_-]*:$' "$file")" -gt 0 ] || return 1
    # Every job block declares the host-mode label.
    [ "$(grep -c '^    runs-on: forge-host$' "$file")" = "$(awk '/^jobs:/{in_jobs=1; next} in_jobs && /^  [a-z_-]+:$/{n++} END{print n+0}' "$file")" ] || return 1
  done
}
no_javascript_actions() { ! grep -rEq '^\s*-?\s*uses:' "$workflows"; }
no_inline_expression_in_shell() { # untrusted values must go through env:, not be spliced into run: scripts
  ! awk '/^\s*run:/{in_run=1; next} /^\s*-? ?name:|^\s*env:/{in_run=0} in_run && /\$\{\{/' "$workflows"/*.yaml | grep -q .
}
ci_runs_on_pull_requests() { grep -q '^  pull_request:' "${workflows}/ci.yaml"; }
ci_builds_with_panic_on_warning() { grep -q -- '--panicOnWarning' "${workflows}/ci.yaml"; }
ci_does_not_touch_deploy() { ! grep -Eqi 'dockhand|webhook' "${workflows}/ci.yaml"; }
hugo_version_pinned_once() { [ "$(grep -rhoE 'HUGO_VERSION:-[0-9.]+' "${template}/scripts" "$workflows" | sort -u | wc -l | tr -d ' ')" = "1" ]; }
install_script_verifies_checksum() { grep -q 'sha256sum -c' "${template}/scripts/install-hugo.sh"; }
install_script_is_posix_sh() { head -n 1 "${template}/scripts/install-hugo.sh" | grep -q '^#!/bin/sh$'; }
content_check_not_preshipped() { [ ! -e "${template}/scripts/check-content.sh" ]; } # that is a backlog issue

check "workflows exist" test -s "${workflows}/ci.yaml"
check "every job runs on the forge-host label" every_job_runs_on_forge_host
check "no workflow uses a JavaScript action (the runner has no node)" no_javascript_actions
check "no \${{ }} expression is spliced into a run script (use env:)" no_inline_expression_in_shell
check "ci runs on pull requests" ci_runs_on_pull_requests
check "ci builds with --panicOnWarning" ci_builds_with_panic_on_warning
check "ci does not touch the deploy path" ci_does_not_touch_deploy
check "the Hugo version is pinned in exactly one place" hugo_version_pinned_once
check "install-hugo.sh verifies the archive checksum" install_script_verifies_checksum
check "install-hugo.sh is POSIX sh (the runner is Alpine busybox)" install_script_is_posix_sh
check "check-content.sh is left to the backlog issue" content_check_not_preshipped

echo "passed=${passed} failed=${failed}"
[ "$failed" -eq 0 ]
