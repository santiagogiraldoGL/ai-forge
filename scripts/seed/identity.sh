#!/usr/bin/env bash
# Identity seed (phase 1): populates LLDAP so Authelia's startup check can bind.
# Needs only the lldap container running (start it with: docker compose ... up -d lldap).
# Idempotent: existing users, groups and memberships are left alone, and a password is only
# (re)set when the user cannot log in with the stored one. All HTTP calls run inside the lldap
# container (busybox wget) against 127.0.0.1:17170, so nothing is published or sent to a host.
#
# Seeded: user `authelia` (bind user, group lldap_strict_readonly), groups forge-admins and
# forge-users, users forge-admin (forge-admins) and developer (forge-users). `admin` is LLDAP's
# own administrator (password in .runtime/secrets/identity/lldap_admin_password).
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

LLDAP_LOCAL_URL="http://127.0.0.1:17170"
LLDAP_CID=""
LLDAP_TOKEN=""
LDAP_BASE_DN="${FORGE_LDAP_BASE_DN:-$(env_value FORGE_LDAP_BASE_DN)}"
LDAP_BASE_DN="${LDAP_BASE_DN:-dc=forge,dc=localhost}"
IDENTITY_SECRETS_DIR="${FORGE_RUNTIME_DIR}/secrets/identity"

# Logs in as USER with the password on stdin; prints the JWT. Non-zero when the login fails.
lldap_login() { # user  (password on stdin)
  local response
  response="$(docker exec -i "$LLDAP_CID" sh -c '
    read -r password
    body="/dev/shm/login.$$"
    printf "{\"username\":\"%s\",\"password\":\"%s\"}" "$1" "$password" > "$body"
    wget -q -O - --header "Content-Type: application/json" --post-file "$body" '"${LLDAP_LOCAL_URL}"'/auth/simple/login
    rc=$?; rm -f "$body"; exit $rc' _ "$1" 2>/dev/null)" || return 1
  printf '%s' "$response" | jq -er '.token'
}

# Runs a GraphQL document as the logged-in admin; prints the JSON response, fails on errors.
lldap_graphql() { # query  [variables-json]
  local body response variables="${2:-}"
  [ -n "$variables" ] || variables='{}'
  body="$(jq -nc --arg query "$1" --argjson variables "$variables" '{query: $query, variables: $variables}')"
  response="$({ printf '%s\n' "$LLDAP_TOKEN"; printf '%s' "$body"; } | docker exec -i "$LLDAP_CID" sh -c '
    read -r token
    body="/dev/shm/gql.$$"
    cat > "$body"
    wget -q -O - --header "Content-Type: application/json" --header "Authorization: Bearer $token" --post-file "$body" '"${LLDAP_LOCAL_URL}"'/api/graphql
    rc=$?; rm -f "$body"; exit $rc' 2>/dev/null)" || die "LLDAP GraphQL request failed"
  if printf '%s' "$response" | jq -e '.errors' >/dev/null 2>&1; then
    die "LLDAP GraphQL error: $(printf '%s' "$response" | jq -c '[.errors[].message]')"
  fi
  printf '%s' "$response"
}

lldap_user_exists() { # user
  lldap_graphql 'query($id: String!) { users(filters: {eq: {field: "uid", value: $id}}) { id } }' \
    "$(jq -nc --arg id "$1" '{id: $id}')" | jq -e '.data.users | length > 0' >/dev/null
}

lldap_group_id() { # group name -> numeric id (empty when absent)
  lldap_graphql '{ groups { id displayName } }' \
    | jq -r --arg name "$1" '.data.groups[] | select(.displayName == $name) | .id'
}

lldap_ensure_group() { # name
  if [ -n "$(lldap_group_id "$1")" ]; then seed_ok "group ${1}"; return 0; fi
  lldap_graphql 'mutation($name: String!) { createGroup(name: $name) { id } }' \
    "$(jq -nc --arg name "$1" '{name: $name}')" >/dev/null
  seed_made "group ${1}"
}

lldap_ensure_membership() { # user group
  local group_id
  group_id="$(lldap_group_id "$2")"
  [ -n "$group_id" ] || die "group ${2} does not exist"
  if lldap_graphql 'query($id: String!) { user(userId: $id) { groups { displayName } } }' \
       "$(jq -nc --arg id "$1" '{id: $id}')" | jq -e --arg group "$2" '.data.user.groups | map(.displayName) | index($group)' >/dev/null; then
    seed_ok "membership ${1} -> ${2}"; return 0
  fi
  lldap_graphql 'mutation($user: String!, $group: Int!) { addUserToGroup(userId: $user, groupId: $group) { ok } }' \
    "$(jq -nc --arg user "$1" --argjson group "$group_id" '{user: $user, group: $group}')" >/dev/null
  seed_made "membership ${1} -> ${2}"
}

lldap_set_password() { # user  (password on stdin; never in argv of the host process)
  { printf '%s\n' "$LLDAP_TOKEN"; cat; } | docker exec -i "$LLDAP_CID" sh -c '
    read -r token
    read -r password
    LLDAP_USER_PASSWORD="$password" /app/lldap_set_password --base-url '"${LLDAP_LOCAL_URL}"' --token "$token" --username "$1" >/dev/null' _ "$1" \
    || die "lldap_set_password failed for ${1}"
}

# Creates the user when missing, then makes sure the stored password works.
lldap_ensure_user() { # user email display_name password_file
  local user="$1" email="$2" display="$3" password_file="$4"
  if lldap_user_exists "$user"; then
    seed_ok "user ${user}"
  else
    lldap_graphql 'mutation($user: CreateUserInput!) { createUser(user: $user) { id } }' \
      "$(jq -nc --arg id "$user" --arg email "$email" --arg display "$display" \
         '{user: {id: $id, email: $email, displayName: $display}}')" >/dev/null
    seed_made "user ${user}"
  fi
  if lldap_login "$user" < "$password_file" >/dev/null; then
    seed_ok "password for ${user} verified"
  else
    lldap_set_password "$user" < "$password_file"
    lldap_login "$user" < "$password_file" >/dev/null || die "login as ${user} still fails after setting its password"
    seed_made "password for ${user}"
  fi
}

seed_identity() {
  require_seed_tools
  seed_step "Identity (LLDAP, base DN ${LDAP_BASE_DN})"
  [ -s "${IDENTITY_SECRETS_DIR}/lldap_admin_password" ] \
    || die "identity secrets missing; run config/identity/scripts/generate-secrets.sh first"
  seed_wait_healthy lldap 120
  LLDAP_CID="$(seed_container lldap)"
  [ -n "$LLDAP_CID" ] || die "lldap is not running; start it first (docker compose ... up -d lldap)"

  LLDAP_TOKEN="$(lldap_login admin < "${IDENTITY_SECRETS_DIR}/lldap_admin_password")" \
    || die "cannot log in to LLDAP as admin with lldap_admin_password (was the LLDAP volume created with another password?)"
  seed_ok "logged in to LLDAP as admin"

  seed_ensure_password forge_admin_password
  seed_ensure_password developer_password

  lldap_ensure_group forge-admins
  lldap_ensure_group forge-users
  lldap_ensure_user authelia authelia@forge.localhost "Authelia bind user" "${IDENTITY_SECRETS_DIR}/authelia_ldap_bind_password"
  lldap_ensure_membership authelia lldap_strict_readonly
  lldap_ensure_user forge-admin forge-admin@forge.localhost "Forge Admin" "$(seed_secret_path forge_admin_password)"
  lldap_ensure_membership forge-admin forge-admins
  lldap_ensure_user developer developer@forge.localhost "Developer" "$(seed_secret_path developer_password)"
  lldap_ensure_membership developer forge-users
  LLDAP_TOKEN=""
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  seed_identity
fi
