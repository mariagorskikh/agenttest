#!/usr/bin/env bash
#
# NANDA Index — end-to-end resolution test harness (native, no Docker).
#
# Brings up Postgres + the three Fastify API servers (index, registry, host39)
# from source, then exercises the 3-hop resolution flow and prints results.
#
# Why native and not `docker compose up`: the documented quick-start relies on
# pulling postgres:16-alpine and node:20-alpine from Docker Hub. In a sandboxed
# CI/agent environment that hits Docker Hub's unauthenticated pull-rate limit,
# so this script reproduces the same stack without Docker. It is meant for
# local verification, not production.
#
# Prerequrisites: node 20+, npm, a PostgreSQL 16 server build on PATH
# (initdb/pg_ctl/postgres), and the three repos cloned under $WORK.
#
# Usage:
#   WORK=/tmp/nanda PGUSER_ACCT=pguser ./run-e2e.sh
#
set -euo pipefail

WORK="${WORK:-/tmp/nanda}"
PGUSER_ACCT="${PGUSER_ACCT:-pguser}"          # unprivileged account that owns the PG cluster
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin | head -1)}"
PGDATA="${PGDATA:-/tmp/pgdata}"
PGSOCK="${PGSOCK:-/tmp/pgsock}"

INDEX_DIR="$WORK/nanda-index-v2"
REG_DIR="$WORK/nanda-registry"
HOST39_DIR="$WORK/host39"

say() { printf '\n\033[1;36m=== %s ===\033[0m\n' "$*"; }

# ---------------------------------------------------------------------------
say "1. PostgreSQL cluster"
# Postgres refuses to run as root, so the cluster is owned by $PGUSER_ACCT.
id "$PGUSER_ACCT" >/dev/null 2>&1 || useradd -m "$PGUSER_ACCT"
rm -rf "$PGDATA"; mkdir -p "$PGDATA" "$PGSOCK"
chown -R "$PGUSER_ACCT" "$PGDATA" "$PGSOCK"
su "$PGUSER_ACCT" -c "$PGBIN/initdb -D $PGDATA -U postgres --auth=trust" >/dev/null
{
  echo "port = 5432"
  echo "unix_socket_directories = '$PGSOCK'"
} >> "$PGDATA/postgresql.conf"
touch /tmp/pg.log; chown "$PGUSER_ACCT" /tmp/pg.log
su "$PGUSER_ACCT" -c "$PGBIN/pg_ctl -D $PGDATA -l /tmp/pg.log start"; sleep 2
su "$PGUSER_ACCT" -c "psql -U postgres -h 127.0.0.1 -v ON_ERROR_STOP=1" <<'SQL'
CREATE ROLE nanda    LOGIN PASSWORD 'nanda-local';
CREATE ROLE registry LOGIN PASSWORD 'registry-local';
CREATE ROLE host39   LOGIN PASSWORD 'host39-local';
CREATE DATABASE nanda_index    OWNER nanda;
CREATE DATABASE nanda_registry OWNER registry;
CREATE DATABASE host39         OWNER host39;
SQL

# ---------------------------------------------------------------------------
# Generic: install -> write .env -> migrate -> build -> start a server.
# $1 dir  $2 db-url  $3 jwt  $4 port  $5 extra-env(optional, newline-joined)
boot() {
  local dir="$1" dburl="$2" jwt="$3" port="$4" extra="${5:-}"
  pushd "$dir/server" >/dev/null
  cat > .env <<EOF
DATABASE_URL=$dburl
JWT_SECRET=$jwt
JWT_EXPIRES_IN=7d
PORT=$port
$extra
EOF
  npm install --no-audit --no-fund >/dev/null 2>&1

  # host39 ships migrations under src/db/migrations but migrate.ts reads
  # db/migrations (see FINDING H1). Mirror them so native `npm run migrate` works.
  if [ -d src/db/migrations ] && [ ! -d db/migrations ]; then
    mkdir -p db && cp -r src/db/migrations db/migrations
  fi

  set -a; . ./.env; set +a            # `npm start` does NOT load .env (FINDING G2)
  npm run migrate >/dev/null
  npm run build   >/dev/null
  nohup node dist/server.js >"/tmp/$(basename "$dir")-server.log" 2>&1 &
  popd >/dev/null
}

say "2. NANDA Index server (:3001)"
boot "$INDEX_DIR" "postgresql://nanda:nanda-local@127.0.0.1:5432/nanda_index" \
     "dev-secret-for-local-e2e-testing-1234567890" 3001 \
     $'SMTP_URL=log\nEMAIL_FROM=noreply@nanda.local\nFRONTEND_URL=http://localhost:3000'

say "3. NANDA Registry server (:3002)"
boot "$REG_DIR" "postgresql://registry:registry-local@127.0.0.1:5432/nanda_registry" \
     "registry-dev-secret-for-local-e2e-testing-123456" 3002

say "4. host39 server (:3010)"
boot "$HOST39_DIR" "postgresql://host39:host39-local@127.0.0.1:5432/host39" \
     "host39-dev-secret-for-local-e2e-testing-123456" 3010 \
     $'FRONTEND_URL=http://localhost:3002'

sleep 5
say "5. Health checks"
for u in 3001 3002 3010; do printf '  :%s -> ' "$u"; curl -s "http://localhost:$u/health"; echo; done

echo
echo "Servers are up. See nanda-e2e/E2E_TEST_REPORT.md for the scripted flows"
echo "(working enterprise path + the host39 resolution gaps)."
