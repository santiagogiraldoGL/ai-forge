#!/usr/bin/env bash
# The vault MCP endpoint (https://obsidian:27124/mcp/) rejects missing or wrong credentials and
# answers an MCP initialize with the real key. The key is read inside the container from the Docker
# secret and handed to curl through a config on stdin: it never appears on any command line.
set -uo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_docker
require_service obsidian_id obsidian

initialize_request='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"forge-smoke","version":"0"}}}'
endpoint="https://127.0.0.1:27124/mcp/"

status_without_key="$(docker exec "${obsidian_id}" curl -ks -o /dev/null -w '%{http_code}' -X POST \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -d "${initialize_request}" "${endpoint}" 2>/dev/null || true)"
case "${status_without_key}" in
  401|403) pass "MCP rejects a request without credentials (${status_without_key})" ;;
  *) fail "MCP without credentials returned '${status_without_key}', expected 401 or 403" ;;
esac

status_wrong_key="$(docker exec "${obsidian_id}" curl -ks -o /dev/null -w '%{http_code}' -X POST \
  -H 'Authorization: Bearer forge-smoke-wrong-key' \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -d "${initialize_request}" "${endpoint}" 2>/dev/null || true)"
case "${status_wrong_key}" in
  401|403) pass "MCP rejects a wrong key (${status_wrong_key})" ;;
  *) fail "MCP with a wrong key returned '${status_wrong_key}', expected 401 or 403" ;;
esac

# Header file for curl is built inside the container (printf is a shell builtin there).
response="$(docker exec -i "${obsidian_id}" bash -c '
  key="$(tr -d "\r\n" < /run/secrets/obsidian_api_key)"
  [ -n "${key}" ] || { echo "EMPTY_KEY"; exit 0; }
  printf "header = \"Authorization: Bearer %s\"\n" "${key}" \
    | curl -ks -K - -X POST -H "Content-Type: application/json" \
        -H "Accept: application/json, text/event-stream" -d "$0" -w "\nHTTP_STATUS:%{http_code}\n" "$1"
' "${initialize_request}" "${endpoint}" 2>/dev/null || true)"
if [[ "${response}" == *"HTTP_STATUS:200"* && "${response}" == *'"serverInfo"'* ]]; then
  pass "MCP initialize succeeds with the API key"
else
  fail "MCP initialize with the API key did not succeed (empty key or wrong status)"
fi

finish
