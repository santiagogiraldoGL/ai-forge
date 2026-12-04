#!/bin/sh
# Creates the `gitea` role and database. Runs once, on first initialisation of the postgres volume,
# via /docker-entrypoint-initdb.d. Idempotent, so it can also be re-run against an existing volume:
#   docker compose -p ai-forge -f infra/compose/compose.yaml -f infra/compose/compose.scm.yaml \
#     exec -T postgres sh /docker-entrypoint-initdb.d/10-gitea-database.sh
# The password is read from the Docker secret and never appears in argv or logs.
set -eu

password_file="${GITEA_DB_PASSWORD_FILE:-/run/secrets/gitea_db_password}"
if [ ! -s "${password_file}" ]; then
  echo "gitea database password secret missing or empty: ${password_file}" >&2
  exit 1
fi

psql -v ON_ERROR_STOP=1 --username "${POSTGRES_USER:-postgres}" --dbname postgres <<SQL
\set gitea_password \`cat ${password_file}\`
SELECT 'CREATE ROLE gitea LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'gitea') \gexec
ALTER ROLE gitea WITH LOGIN PASSWORD :'gitea_password';
SELECT 'CREATE DATABASE gitea OWNER gitea ENCODING ''UTF8'' TEMPLATE template0'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'gitea') \gexec
REVOKE ALL ON DATABASE gitea FROM PUBLIC;
GRANT ALL ON DATABASE gitea TO gitea;
SQL
echo "gitea role and database ensured"
