#!/usr/bin/env bash
# Rehearsal of the production release on one machine, against a throwaway database. It runs the
# steps of docs/deploy/production-go-live.md that do not touch a server, a domain or a mail account:
#
#   build (deploy/build-release.sh), unpack, the production environment (deploy/env.example, with
#   fresh secrets), refusals (no PHX_HOST, no RESEND_API_KEY, tester roles on
#   production), migrate, seed (twice), start, /health, the three game ports, the website and its
#   downloads, the smoke test (deploy/production/smoke-test.sh) with a login through the bot kit,
#   a dump and a restore of the database, a clean stop and a second start.
#
#   deploy/test/rehearse-release.sh [--tarball FILE] [--work DIR] [--keep]
#
# NEVER run this against the production server: it creates a database, a smoke account and a
# realm row in the database it is given, and it starts a server on this machine's ports.
#
# Settings (environment):
#   REHEARSAL_ADMIN_URL   a Postgres URL with the right to create databases, for example
#                         ecto://bezgelor:bezgelor_dev@127.0.0.1:5432/postgres (required)
#   HEX_HOME, HEX_OFFLINE on a machine without network access, point HEX_HOME at a writable copy of
#                         the Hex home that holds the registry cache, and set HEX_OFFLINE=1
#   SKIP_ASSETS           1 (default) builds without the portal's assets, which need the network
#                         (tailwind, esbuild). The website then has no styling: say so when reporting.
#                         0 builds them (needs the network).
#   PORTAL_PORT, API_PORT, AUTH_PORT, REALM_PORT, WORLD_PORT
#                         the ports (defaults 4000, 4002, 6600, 23115, 24000; the production values)
#   WORK                  scratch directory (default: a new directory under TMPDIR)
#
# Exit status 0 when every check passes. The log of the run is in $WORK/rehearsal.log.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TARBALL=""
WORK="${WORK:-}"
KEEP=0
SKIP_ASSETS="${SKIP_ASSETS:-1}"
PORTAL_PORT="${PORTAL_PORT:-4000}"
API_PORT="${API_PORT:-4002}"
AUTH_PORT="${AUTH_PORT:-6600}"
REALM_PORT="${REALM_PORT:-23115}"
WORLD_PORT="${WORLD_PORT:-24000}"
failures=0
checks=0

while [ $# -gt 0 ]; do
  case "$1" in
    --tarball) TARBALL="${2:?}"; shift 2 ;;
    --work) WORK="${2:?}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h | --help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
    *) echo "rehearse: unknown option $1" >&2; exit 2 ;;
  esac
done

: "${REHEARSAL_ADMIN_URL:?set REHEARSAL_ADMIN_URL (a Postgres URL that may create databases)}"
for tool in psql curl jq openssl python3 tar; do
  command -v "$tool" >/dev/null 2>&1 || { echo "rehearse: $tool is required" >&2; exit 1; }
done

WORK="${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/bezgelor-rehearsal.XXXXXX")}"
mkdir -p "$WORK"
LOG="$WORK/rehearsal.log"
: >"$LOG"
DB="bezgelor_rehearsal_$$"
REL="$WORK/release"
ENV_FILE="$WORK/production.env"
SMOKE_EMAIL="smoke-$$@rehearsal.example"
SMOKE_PASSWORD="rehearsal-$(openssl rand -hex 8)"

# psql, pg_dump and pg_restore take postgresql:// URLs; the release takes ecto:// (DATABASE_URL).
pg_url() { printf '%s' "${1/#ecto:\/\//postgresql://}"; }

say() { printf '%s\n' "$*" | tee -a "$LOG"; }
section() { say ""; say "== $*"; }
ok() {
  checks=$((checks + 1))
  say "ok    $*"
}
bad() {
  checks=$((checks + 1))
  failures=$((failures + 1))
  say "FAIL  $*"
}
expect() { # description, command...: passes when the command exits 0
  local what="$1"
  shift
  if "$@" >>"$LOG" 2>&1; then ok "$what"; else bad "$what"; fi
}
refuse() { # description, command...: passes when the command exits non-zero
  local what="$1"
  shift
  if "$@" >>"$LOG" 2>&1; then bad "$what (it started)"; else ok "$what"; fi
}

# --- Build and unpack ----------------------------------------------------------------------------

section "build"
if [ -z "$TARBALL" ]; then
  say "building: SKIP_ASSETS=$SKIP_ASSETS deploy/build-release.sh (this compiles the umbrella in prod; it takes a while)"
  TARBALL="$(cd "$repo" && SKIP_ASSETS="$SKIP_ASSETS" deploy/build-release.sh 2>>"$LOG" | tail -n1)"
fi
if [ -f "$TARBALL" ]; then ok "release tarball $(basename "$TARBALL")"; else
  bad "no release tarball (see $LOG)"
  exit 1
fi
rm -rf "$REL"
mkdir -p "$REL"
tar -xzf "$TARBALL" -C "$REL"
[ -x "$REL/bin/bezgelor" ] && ok "the release unpacks with bin/bezgelor" || { bad "bin/bezgelor is missing"; exit 1; }
[ "$SKIP_ASSETS" = 1 ] && say "note  the portal's assets were not built (SKIP_ASSETS=1): the website is unstyled in this rehearsal"

# --- Database ------------------------------------------------------------------------------------

section "database"
admin_db_url="$REHEARSAL_ADMIN_URL"
admin_pg="$(pg_url "$admin_db_url")"
db_base="${admin_db_url%/*}"
DATABASE_URL="$db_base/$DB"
DB_PG="$(pg_url "$DATABASE_URL")"
psql "$admin_pg" -q -c "DROP DATABASE IF EXISTS \"$DB\"" >>"$LOG" 2>&1
expect "create the throwaway database $DB" psql "$admin_pg" -q -c "CREATE DATABASE \"$DB\""
cleanup_db() {
  if [ "$KEEP" = 0 ]; then
    psql "$admin_pg" -q -c "DROP DATABASE IF EXISTS \"$DB\"" >>"$LOG" 2>&1
    psql "$admin_pg" -q -c "DROP DATABASE IF EXISTS \"${DB}_restore\"" >>"$LOG" 2>&1
  fi
}

# --- Environment (deploy/env.example, filled in as bezgelor-instance would) -----------------

section "environment"
umask 077
cat >"$ENV_FILE" <<EOF
DATABASE_URL=$DATABASE_URL
SECRET_KEY_BASE=$(openssl rand -base64 48)
CLOAK_KEY=$(openssl rand -base64 32)
PHX_HOST=rehearsal.example
PHX_SERVER=true
PHX_IP=127.0.0.1
PORT=$PORTAL_PORT
API_IP=127.0.0.1
API_PORT=$API_PORT
RELEASE_TMP=$WORK/tmp
BEZGELOR_DATA_DIR=$WORK/data
BEZGELOR_TERRAIN_DIR=$WORK/terrain
AUTH_PORT=$AUTH_PORT
REALM_PORT=$REALM_PORT
WORLD_PORT=$WORLD_PORT
REALM_ID=1
REALM_NAME="Bezgelor"
WORLD_PUBLIC_ADDRESS=127.0.0.1
RESEND_API_KEY=re_rehearsal_not_a_key
INSTANCE_NAME=production
RELEASE_NODE=bezgelor_rehearsal
EOF
mkdir -p "$WORK/tmp" "$WORK/data" "$WORK/terrain"
ok "environment written (fresh secrets; $ENV_FILE, mode 0600)"

# However the run ends, the server stops and the throwaway database goes (unless --keep).
on_exit() {
  if [ -x "$REL/bin/bezgelor" ]; then
    (set -a; . "$ENV_FILE"; set +a; cd "$REL" && bin/bezgelor stop) >/dev/null 2>&1 || true
  fi
  cleanup_db
}
trap on_exit EXIT

# Run a release command with the environment file: rel_run [VAR=value ...] -- bin/bezgelor args...
rel_run() {
  local extra=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do extra+=("$1"); shift; done
  [ "${1:-}" = -- ] && shift
  (
    set -a
    . "$ENV_FILE"
    set +a
    for kv in ${extra[@]+"${extra[@]}"}; do
      export "$kv"
    done
    cd "$REL" && "$@"
  )
}

# --- Refusals: the server must not start misconfigured ----------------------------------------

section "refusals at start"
refuse "no PHX_HOST: the release refuses to start" rel_run PHX_HOST= -- bin/bezgelor eval "1"
refuse "no RESEND_API_KEY: the release refuses to start" rel_run RESEND_API_KEY= -- bin/bezgelor eval "1"
refuse "no WORLD_PUBLIC_ADDRESS: the release refuses to start" rel_run WORLD_PUBLIC_ADDRESS= -- bin/bezgelor eval "1"
refuse "a bad CHAT_LOG_RETENTION_DAYS: the release refuses to start" rel_run CHAT_LOG_RETENTION_DAYS=-3 -- bin/bezgelor eval "1"
refuse "tester roles on production: the world server refuses (InstanceGuard)" \
  rel_run INSTANCE_DEFAULT_ROLES=Tester -- bin/bezgelor eval "BezgelorWorld.InstanceGuard.enforce!()"
expect "production with no default roles passes the guard" \
  rel_run -- bin/bezgelor eval "BezgelorWorld.InstanceGuard.enforce!()"
expect "the testing label may give tester roles (positive control)" \
  rel_run INSTANCE_NAME=testing INSTANCE_DEFAULT_ROLES=Tester -- bin/bezgelor eval "BezgelorWorld.InstanceGuard.enforce!()"

# --- Database: migrations and seeding ----------------------------------------------------------

section "migrations and seeding"
expect "migrate (BezgelorDb.Release.migrate/0)" rel_run -- bin/bezgelor eval "BezgelorDb.Release.migrate()"
expect "seed (BezgelorDb.Release.seed/0), first run" rel_run -- bin/bezgelor eval "BezgelorDb.Release.seed()"
expect "seed again: idempotent" rel_run -- bin/bezgelor eval "BezgelorDb.Release.seed()"
realms="$(psql "$DB_PG" -Atc "SELECT count(*) FROM realms WHERE id = 1 AND address = '127.0.0.1' AND port = $WORLD_PORT" 2>>"$LOG")"
[ "$realms" = 1 ] && ok "the realm row is written (id 1, the world address and port)" || bad "the realm row is missing or wrong ($realms)"
roles="$(psql "$DB_PG" -Atc "SELECT count(*) FROM roles" 2>>"$LOG")"
[ "${roles:-0}" -gt 0 ] && ok "the built-in roles are seeded ($roles roles)" || bad "no roles were seeded"

# --- Start -------------------------------------------------------------------------------------

section "start"
# The server runs in the foreground of its own process, as systemd runs it; `exec` makes the
# process the Erlang VM itself, so its pid is the one SIGTERM goes to.
start_server() {
  (
    set -a
    . "$ENV_FILE"
    set +a
    cd "$REL" && exec bin/bezgelor start </dev/null >>"$WORK/server.log" 2>&1
  ) &
  echo $! >"$WORK/server.pid"
}
# Stop the way systemd does (KillSignal=SIGTERM, deploy/systemd/bezgelor@.service), and wait for exit.
stop_server() {
  local pid i t0
  pid="$(cat "$WORK/server.pid" 2>/dev/null)"
  t0=$(date +%s)
  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
    bad "no running server to stop"
    return
  fi
  kill -TERM "$pid"
  for i in $(seq 1 180); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  if kill -0 "$pid" 2>/dev/null; then
    bad "the server did not exit within 180 s of SIGTERM"
  else
    ok "SIGTERM stops the server in $(( $(date +%s) - t0 )) s (as the unit does)"
  fi
}
wait_health() {
  local i body
  for i in $(seq 1 120); do
    body="$(curl -s --max-time 3 "http://127.0.0.1:$API_PORT/health" 2>/dev/null)"
    if printf '%s' "$body" | jq -e '.status' >/dev/null 2>&1; then
      printf '%s' "$body" >>"$LOG"
      return 0
    fi
    sleep 2
  done
  return 1
}
start_server
if wait_health; then
  ok "/health answers on 127.0.0.1:$API_PORT within 4 minutes: $(curl -s "http://127.0.0.1:$API_PORT/health" | jq -c '{status, realm: .realm}' 2>/dev/null)"
else
  bad "/health does not answer; the server log is in $WORK/server.log"
fi
for port in "$AUTH_PORT" "$REALM_PORT" "$WORLD_PORT"; do
  if (timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/$port") 2>/dev/null; then ok "port $port answers"; else bad "port $port does not answer"; fi
done
health_auth="$(curl -s "http://127.0.0.1:$API_PORT/health" | jq -r '.listeners.auth.status // .auth.status // empty' 2>/dev/null)"
[ -n "$health_auth" ] && say "note  /health reports the auth listener as: $health_auth"

# --- The website and the downloads --------------------------------------------------------------

section "website"
expect "the portal answers 200 on 127.0.0.1:$PORTAL_PORT" curl -sf -o /dev/null --max-time 30 "http://127.0.0.1:$PORTAL_PORT/"
zip="$WORK/field-kit.zip"
code="$(curl -s -o "$zip" -w '%{http_code}' --max-time 60 "http://127.0.0.1:$PORTAL_PORT/downloads/field-kit.zip")"
if [ "$code" = 200 ] && [ "$(head -c 2 "$zip")" = PK ]; then ok "the Field Kit zip is served from the release"; else bad "the Field Kit zip answers $code"; fi
installer_host="$(curl -s --max-time 30 "http://127.0.0.1:$PORTAL_PORT/downloads/bezgelor-linux.sh" | grep -c 'BAKED_SERVER="127.0.0.1"')"
[ "$installer_host" -ge 1 ] && ok "the Linux installer is served with the request's host" || bad "the Linux installer does not carry the host"

# --- Smoke test, with a login through the bot kit -----------------------------------------------

section "smoke test"
expect "smoke-test.sh: a smoke account is created (database, no e-mail)" \
  rel_run -- bin/bezgelor eval "{:ok, {:ok, _}, _} = Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _ -> BezgelorDb.Accounts.create_account(\"$SMOKE_EMAIL\", \"$SMOKE_PASSWORD\") end)"
smoke_out="$(SMOKE_EMAIL="$SMOKE_EMAIL" SMOKE_PASSWORD="$SMOKE_PASSWORD" SMOKE_CLOSED_PORTS="" \
  "$repo/deploy/production/smoke-test.sh" --url "http://127.0.0.1:$PORTAL_PORT" --host 127.0.0.1 \
  --game-host 127.0.0.1 2>&1)"
smoke_rc=$?
printf '%s\n' "$smoke_out" >>"$LOG"
if [ "$smoke_rc" = 0 ]; then ok "smoke-test.sh passes (website, downloads, ports, login)"; else
  bad "smoke-test.sh fails"
  printf '%s\n' "$smoke_out" | grep -E "FAIL|skip" | sed 's/^/        /' | tee -a "$LOG"
fi
case "$smoke_out" in *"login as the smoke account; realms:"*) ok "the bot kit logs in and reads the realm list" ;; *) bad "no login through the bot kit" ;; esac

# --- Database dump and restore ------------------------------------------------------------------

section "database dump and restore"
dump="$WORK/$DB-$(date -u +%Y%m%dT%H%M%SZ).dump"
expect "pg_dump custom format" pg_dump --format=custom --file="$dump" "$DB_PG"
expect "pg_restore reads the table of contents" pg_restore --list "$dump"
psql "$admin_pg" -q -c "DROP DATABASE IF EXISTS \"${DB}_restore\"" >>"$LOG" 2>&1
expect "create a scratch database for the restore" psql "$admin_pg" -q -c "CREATE DATABASE \"${DB}_restore\""
expect "pg_restore into the scratch database" pg_restore --exit-on-error --dbname="$(pg_url "$db_base")/${DB}_restore" "$dump"
accounts_src="$(psql "$DB_PG" -Atc "SELECT count(*) FROM accounts" 2>>"$LOG")"
accounts_dst="$(psql "$(pg_url "$db_base")/${DB}_restore" -Atc "SELECT count(*) FROM accounts" 2>>"$LOG")"
if [ -n "$accounts_src" ] && [ "$accounts_src" = "$accounts_dst" ]; then ok "the restored database has the same accounts ($accounts_dst)"; else bad "accounts differ: $accounts_src and $accounts_dst"; fi
# bezgelor-backup needs root to run pg_dump as postgres; its dry run shows what it would do with this environment file.
if ENV_FILE="$ENV_FILE" CONF_DIR="$WORK/none" BACKUP_DIR="$WORK/backups" \
  "$repo/deploy/bin/bezgelor-backup" --instance rehearsal --dry-run dump >>"$LOG" 2>&1; then
  ok "bezgelor-backup reads the database name from the environment file (dry run)"
else
  bad "bezgelor-backup dry run failed"
fi

# --- Stop and start again ---------------------------------------------------------------------

section "stop and start"
stop_server
if curl -s --max-time 2 "http://127.0.0.1:$API_PORT/health" >/dev/null 2>&1; then bad "/health still answers after stop"; else ok "/health is gone after stop"; fi
start_server
if wait_health; then ok "the release starts again on the same database"; else bad "the second start does not answer /health"; fi
stop_server

say ""
if [ "$failures" -eq 0 ]; then
  say "rehearsal: $checks checks, all passed (log: $LOG)"
else
  say "rehearsal: $failures of $checks checks FAILED (log: $LOG)"
  exit 1
fi
