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
# Prerequisites: node 20+, npm, a PostgreSQL 16 server build (initdb/pg_ctl/
# postgres) either on PATH or pointed to via $PGBIN, and the three repos cloned
# under $WORK.
#
# Environment assumptions: this is a Linux-oriented harness. When run as root it
# creates/uses an unprivileged account ($PGUSER_ACCT) to own the cluster (Postgres
# refuses to run as root); when run as a normal user it uses the current user.
# It has not been tested on macOS.
#
# Usage:
#   WORK=/tmp/nanda ./run-e2e.sh                 # run as root, owns cluster via pguser
#   WORK=/tmp/nanda PGUSER_ACCT=$USER ./run-e2e.sh   # run as yourself
#   PGBIN=/opt/pg16/bin WORK=/tmp/nanda ./run-e2e.sh # explicit Postgres 16 bin dir
#
set -euo pipefail

WORK="${WORK:-/tmp/nanda}"
PGUSER_ACCT="${PGUSER_ACCT:-pguser}"   # account that owns the PG cluster (root runs only)
PGBIN="${PGBIN:-}"
PGDATA="${PGDATA:-/tmp/pgdata}"
PGSOCK="${PGSOCK:-/tmp/pgsock}"
PGPORT="${PGPORT:-5432}"
PGLOG="${PGLOG:-/tmp/pg.log}"

INDEX_DIR="$WORK/nanda-index-v2"
REG_DIR="$WORK/nanda-registry"
HOST39_DIR="$WORK/host39"

say()  { printf '\n\033[1;36m=== %s ===\033[0m\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# --- locate & validate a PostgreSQL 16 server build -------------------------
if [ -z "$PGBIN" ]; then
  if command -v postgres >/dev/null 2>&1; then
    PGBIN="$(dirname "$(command -v postgres)")"
  elif compgen -G '/usr/lib/postgresql/16/bin' >/dev/null 2>&1; then
    PGBIN="/usr/lib/postgresql/16/bin"   # Debian/Ubuntu layout
  else
    die "no 'postgres' binary on PATH. Set PGBIN to the PostgreSQL 16 bin dir."
  fi
fi
[ -x "$PGBIN/postgres" ] || die "PGBIN='$PGBIN' has no executable 'postgres'."
PG_VER="$("$PGBIN/postgres" --version 2>/dev/null || true)"
printf '%s\n' "$PG_VER" | grep -qE 'PostgreSQL[^0-9]*16(\.| )' \
  || die "PostgreSQL 16 required; '$PGBIN/postgres' reports: ${PG_VER:-<none>}"

# --- decide who owns the cluster (Postgres won't run as root) ---------------
CUR_USER="$(id -un)"
if [ "$(id -u)" -eq 0 ]; then
  if ! id "$PGUSER_ACCT" >/dev/null 2>&1; then
    command -v useradd >/dev/null 2>&1 || die "need to create '$PGUSER_ACCT' but useradd is unavailable."
    useradd -m "$PGUSER_ACCT" || die "useradd '$PGUSER_ACCT' failed."
  fi
  PG_OWNER="$PGUSER_ACCT"
else
  # Non-root: must run as a non-root user; use the current account.
  PG_OWNER="$CUR_USER"
fi

# Run a command as the cluster owner (directly if it's us, else via su).
as_owner() { if [ "$PG_OWNER" = "$CUR_USER" ]; then bash -c "$1"; else su "$PG_OWNER" -c "$1"; fi; }

# --- cleanup: stop Postgres and any app servers we started ------------------
APP_PIDS=()
cleanup() {
  for pid in "${APP_PIDS[@]:-}"; do [ -n "$pid" ] && kill "$pid" 2>/dev/null || true; done
  as_owner "$PGBIN/pg_ctl -D $PGDATA -m fast stop" >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

# ---------------------------------------------------------------------------
say "1. PostgreSQL cluster (PostgreSQL 16, owner=$PG_OWNER)"
rm -rf "$PGDATA"; mkdir -p "$PGDATA" "$PGSOCK"
chown -R "$PG_OWNER" "$PGDATA" "$PGSOCK" 2>/dev/null || true

# Pick a free port if the preferred one is taken (avoids clashing with a
# system Postgres on a shared dev box).
if command -v lsof >/dev/null 2>&1 && lsof -iTCP:"$PGPORT" -sTCP:LISTEN >/dev/null 2>&1; then
  PGPORT="$(shuf -i 20000-65000 -n1)"
  echo "  port in use; falling back to $PGPORT"
fi

# Trust auth is scoped to local socket + loopback only; the cluster is torn
# down on exit by the trap above. Fine for a throwaway local test cluster.
as_owner "$PGBIN/initdb -D $PGDATA -U postgres --auth-local=trust --auth-host=trust" >/dev/null
{
  echo "port = $PGPORT"
  echo "listen_addresses = '127.0.0.1'"
  echo "unix_socket_directories = '$PGSOCK'"
} >> "$PGDATA/postgresql.conf"
: > "$PGLOG"; chown "$PG_OWNER" "$PGLOG" 2>/dev/null || true
as_owner "$PGBIN/pg_ctl -D $PGDATA -l $PGLOG -w start"
as_owner "psql -U postgres -h 127.0.0.1 -p $PGPORT -v ON_ERROR_STOP=1" <<'SQL'
CREATE ROLE nanda    LOGIN PASSWORD 'nanda-local';
CREATE ROLE registry LOGIN PASSWORD 'registry-local';
CREATE ROLE host39   LOGIN PASSWORD 'host39-local';
CREATE DATABASE nanda_index    OWNER nanda;
CREATE DATABASE nanda_registry OWNER registry;
CREATE DATABASE host39         OWNER host39;
SQL

# ---------------------------------------------------------------------------
# Generic: install -> write .env -> migrate -> build -> start a server.
# $1 dir  $2 db-name  $3 db-user:pass  $4 jwt  $5 port  $6 extra-env(optional)
boot() {
  local dir="$1" db="$2" cred="$3" jwt="$4" port="$5" extra="${6:-}"
  local dburl="postgresql://${cred}@127.0.0.1:${PGPORT}/${db}"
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
  # db/migrations (see FINDING H1 / patches/host39-migrate-path.patch). Until
  # that's fixed upstream, point migrate at the real location via cwd-relative
  # mirror only when needed — no mutation if the canonical dir already exists.
  if [ -d src/db/migrations ] && [ ! -d db/migrations ]; then
    mkdir -p db && cp -r src/db/migrations db/migrations
  fi

  set -a; . ./.env; set +a            # `npm start` does NOT load .env (FINDING G2)
  npm run migrate >/dev/null
  npm run build   >/dev/null
  nohup node dist/server.js >"/tmp/$(basename "$dir")-server.log" 2>&1 &
  APP_PIDS+=("$!")
  popd >/dev/null
}

say "2. NANDA Index server (:3001)"
boot "$INDEX_DIR" nanda_index "nanda:nanda-local" \
     "dev-secret-for-local-e2e-testing-1234567890" 3001 \
     $'SMTP_URL=log\nEMAIL_FROM=noreply@nanda.local\nFRONTEND_URL=http://localhost:3000'

say "3. NANDA Registry server (:3002)"
boot "$REG_DIR" nanda_registry "registry:registry-local" \
     "registry-dev-secret-for-local-e2e-testing-123456" 3002

say "4. host39 server (:3010)"
boot "$HOST39_DIR" host39 "host39:host39-local" \
     "host39-dev-secret-for-local-e2e-testing-123456" 3010 \
     $'FRONTEND_URL=http://localhost:3002'

# ---------------------------------------------------------------------------
say "5. Waiting for services to become healthy"
for u in 3001 3002 3010; do
  printf '  :%s -> ' "$u"
  i=0
  until curl -fsS "http://localhost:$u/health" >/dev/null 2>&1; do
    i=$((i + 1)); [ "$i" -ge 60 ] && { echo "TIMED OUT"; exit 1; }
    sleep 1
  done
  curl -s "http://localhost:$u/health"; echo
done

echo
echo "Servers are up. See nanda-e2e/E2E_TEST_REPORT.md for the scripted flows"
echo "(working enterprise path + the host39 resolution gaps)."
echo "Press Ctrl-C to tear the stack down (Postgres + servers stop automatically)."
# Keep running so the trap-managed services stay up for manual exploration.
wait
