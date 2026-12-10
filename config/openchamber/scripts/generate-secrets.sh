#!/usr/bin/env bash
# Prepare the OpenChamber module's local state under .runtime/ (Git-ignored). Idempotent: an existing
# password is never overwritten. The password value is never printed.
#
#   .runtime/secrets/openchamber/ui_password   random UI password (Docker secret)
#   .runtime/openchamber/*                     bind-mount directories, writable for uid 1000 (the image user)
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
secrets_dir="${repo_root}/.runtime/secrets/openchamber"
state_dir="${repo_root}/.runtime/openchamber"

umask 077   # parents are private (0700); the mounted directories below are opened up for the container user
mkdir -p "${secrets_dir}" "${state_dir}"
chmod 700 "${state_dir}"

for dir in claude cache opencode-config opencode-share opencode-state app workspaces; do
  mkdir -p "${state_dir}/${dir}"
  chmod 777 "${state_dir}/${dir}"
done
echo "ready    openchamber state directories"

target="${secrets_dir}/ui_password"
if [[ -s "${target}" ]]; then
  echo "exists   ui_password"
else
  # The file is 0644 inside a 0700 directory so uid 1000 can read the bind-mounted secret on Linux.
  LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32 > "${target}"
  chmod 644 "${target}"
  echo "created  ui_password"
fi
