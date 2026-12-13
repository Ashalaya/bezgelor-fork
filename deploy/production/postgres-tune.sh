#!/usr/bin/env bash
# Apply deploy/postgresql-bezgelor.conf to the PostgreSQL cluster on this host. Run as root, once, in a
# release's maintenance window (deploy/production/RUNBOOK.md, "PostgreSQL settings"): shared_buffers and
# shared_preload_libraries need a restart of Postgres, and the game servers must be stopped for it.
#
#   sudo postgres-tune.sh [--dry-run] [--stop-services] [--skip-offsite-copy] [--conf FILE]
#                         [--instance NAME ...]
#   sudo postgres-tune.sh --rollback [--dry-run] [--stop-services]
#
# What it does, in order (a step that is already done is skipped, so it is safe to run twice):
#   1. checks (read only): the cluster is online, the settings file reads, the libraries it preloads are
#      installed, nothing else sets shared_preload_libraries or overrides these settings (postgresql.auto.conf),
#      include_dir is on, and the settings file passes `postgres -C` in a staged copy of the configuration;
#   2. takes a fresh dump of every non-disposable instance with bezgelor-backup and stops if that fails;
#   3. installs the file as conf.d/bezgelor.conf (adds include_dir 'conf.d' to postgresql.conf if it is
#      missing) and validates the installed configuration again; any failure puts the old files back;
#   4. restarts Postgres only if a restart-only setting changes (or a preloaded library is added), and only
#      when no game server is running (--stop-services stops them cleanly first); if Postgres does not come
#      back, the old files are put back and it is restarted again;
#   5. CREATE EXTENSION IF NOT EXISTS pg_stat_statements in each instance's database on this cluster;
#   6. reads every setting back, checks the extension and auto_explain, and, for a running instance, waits for
#      /health to report the database up. It prints a summary.
# It never starts a game server; the release step does that.
#
#   --dry-run             do every read-only check and print what would be done; change nothing
#   --stop-services       systemctl stop every running bezgelor@NAME (a clean stop saves queued progress)
#                         when Postgres has to restart; without it a running server makes the script refuse
#   --skip-offsite-copy   the dump is local only (about 15 s); without it bezgelor-backup also copies it off
#                         the server and prunes the object store, which took 5 minutes on 2026-12-10. Copy it
#                         afterwards: bezgelor-offsite put FILE
#   --conf FILE           the settings file (default: postgresql-bezgelor.conf next to this script or one
#                         directory up)
#   --instance NAME       an instance of /etc/bezgelor/NAME.env to handle (repeatable; default: every env
#                         file that has a DATABASE_URL)
#   --rollback            remove conf.d/bezgelor.conf and restart Postgres if a restart is needed to undo it
#
# Exit status: 0 done (or already done), 1 a step failed (the message says what was put back), 2 the settings
# read back are not the ones in the file, 3 refused before changing anything.
#
# For tests the host's names can be set: PG_VERSION (16), PG_CLUSTER (main), PG_SERVICE
# (postgresql@VERSION-CLUSTER), CONF_DIR (/etc/bezgelor), BACKUP_TOOL (/usr/local/sbin/bezgelor-backup),
# SYSTEMCTL, HEALTH_WAIT (120 s) and RESTART_WAIT (90 s).
set -euo pipefail

PG_VERSION="${PG_VERSION:-16}"
PG_CLUSTER="${PG_CLUSTER:-main}"
PG_SERVICE="${PG_SERVICE:-postgresql@${PG_VERSION}-${PG_CLUSTER}}"
PG_ETC="/etc/postgresql/${PG_VERSION}/${PG_CLUSTER}"
PG_BIN="/usr/lib/postgresql/${PG_VERSION}/bin"
PG_LIB="/usr/lib/postgresql/${PG_VERSION}/lib"
PG_EXT="/usr/share/postgresql/${PG_VERSION}/extension"
CONF_DIR="${CONF_DIR:-/etc/bezgelor}"
BACKUP_TOOL="${BACKUP_TOOL:-/usr/local/sbin/bezgelor-backup}"
SYSTEMCTL="${SYSTEMCTL:-systemctl}"
HEALTH_WAIT="${HEALTH_WAIT:-120}"
RESTART_WAIT="${RESTART_WAIT:-90}"
TARGET_NAME="bezgelor.conf"
SUPERSEDED_NAME="bezgelor-statements.conf"
TARGET="$PG_ETC/conf.d/$TARGET_NAME"
SUPERSEDED="$PG_ETC/conf.d/$SUPERSEDED_NAME"

DRY_RUN=0
STOP_SERVICES=0
SKIP_OFFSITE=0
ROLLBACK_MODE=0
CONF_SRC=""
INSTANCES=()

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
  exit 3
}
log() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { # status message
  local status="$1"
  shift
  printf 'postgres-tune: %s\n' "$*" >&2
  exit "$status"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run | -n) DRY_RUN=1 ;;
    --stop-services) STOP_SERVICES=1 ;;
    --skip-offsite-copy) SKIP_OFFSITE=1 ;;
    --rollback) ROLLBACK_MODE=1 ;;
    --conf)
      CONF_SRC="${2:-}"
      [ -n "$CONF_SRC" ] || die 3 "--conf needs a file"
      shift
      ;;
    --instance)
      [[ "${2:-}" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || die 3 "--instance needs an instance name"
      INSTANCES+=("$2")
      shift
      ;;
    -h | --help) usage ;;
    *) usage ;;
  esac
  shift
done

# Run a command that changes something, or say that it would be run.
act() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

[ "$(id -u)" = 0 ] || die 3 "run as root (sudo): it reads /etc/bezgelor and restarts Postgres"
command -v runuser >/dev/null || die 3 "runuser is missing"

# -- Postgres access -----------------------------------------------------------------------------

PG_PORT="$(pg_lsclusters --no-header 2>/dev/null | awk -v v="$PG_VERSION" -v c="$PG_CLUSTER" '$1 == v && $2 == c { print $3 }')"
[ -n "$PG_PORT" ] || die 3 "no PostgreSQL $PG_VERSION cluster named $PG_CLUSTER (pg_lsclusters)"
cluster_online() {
  pg_lsclusters --no-header | awk -v v="$PG_VERSION" -v c="$PG_CLUSTER" '$1 == v && $2 == c { print $4 }' | grep -qx online
}
PG_DATA="$(pg_lsclusters --no-header | awk -v v="$PG_VERSION" -v c="$PG_CLUSTER" '$1 == v && $2 == c { print $6 }')"

# psql as the postgres user against the cluster: pg DATABASE SQL
pg() {
  runuser -u postgres -- psql -X -q -At -p "$PG_PORT" -v ON_ERROR_STOP=1 -d "$1" -c "$2"
}

# -- The settings file ---------------------------------------------------------------------------

if [ -z "$CONF_SRC" ]; then
  for candidate in "$here/postgresql-bezgelor.conf" "$here/../postgresql-bezgelor.conf"; do
    if [ -f "$candidate" ]; then
      CONF_SRC="$candidate"
      break
    fi
  done
fi

# "key<TAB>value" for every setting of a file (quotes kept as written, comments and blank lines gone).
settings_of() {
  sed -n 's/^[[:space:]]*\([a-z_][a-z0-9_.]*\)[[:space:]]*=[[:space:]]*\(.*[^[:space:]]\)[[:space:]]*$/\1\t\2/p' "$1"
}

# A comparable form of a value: no quotes, spaces or case.
norm() { printf '%s' "$1" | tr -d "' \t" | tr '[:upper:]' '[:lower:]'; }
is_number() { [[ "$1" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; }
same_value() { # wanted actual
  local a b
  a="$(norm "$1")"
  b="$(norm "$2")"
  if [ "$a" = "$b" ]; then return 0; fi
  if is_number "$a" && is_number "$b"; then
    awk -v a="$a" -v b="$b" 'BEGIN { exit !(a + 0 == b + 0) }'
    return
  fi
  return 1
}

# A setting's running value.
show() { pg postgres "SHOW \"$1\"" 2>/dev/null || true; }

wanted_libs() { settings_of "$CONF_SRC" | awk -F'\t' '$1 == "shared_preload_libraries" { print $2 }' | tr -d "' " | tr ',' ' '; }

# -- Instances ------------------------------------------------------------------------------------

db_of() { # env file: the database name of its DATABASE_URL, when it is on this cluster
  local url hostport host port db
  url="$(sed -n 's/^DATABASE_URL=//p' "$1" | tail -n1)"
  [ -n "$url" ] || return 0
  hostport="$(printf '%s' "$url" | sed -n 's|^[a-z]*://[^@/]*@\([^/?]*\).*|\1|p')"
  db="$(printf '%s' "$url" | sed -n 's|^[a-z]*://[^/]*/\([^?]*\).*|\1|p')"
  host="${hostport%%:*}"
  port="${hostport##*:}"
  [ "$port" = "$hostport" ] && port=5432
  case "$host" in 127.0.0.1 | localhost | "") ;; *) return 0 ;; esac
  [ "$port" = "$PG_PORT" ] || return 0
  [[ "$db" =~ ^[A-Za-z0-9_]+$ ]] || return 0
  printf '%s' "$db"
}

if [ ${#INSTANCES[@]} -eq 0 ]; then
  for f in "$CONF_DIR"/*.env; do
    [ -f "$f" ] || continue
    grep -q '^DATABASE_URL=' "$f" || continue
    n="$(basename "$f" .env)"
    [[ "$n" =~ ^[a-z][a-z0-9-]{0,30}$ ]] && INSTANCES+=("$n")
  done
fi

declare -A INST_DB INST_DISPOSABLE INST_API
for n in "${INSTANCES[@]}"; do
  f="$CONF_DIR/$n.env"
  [ -f "$f" ] || die 3 "no $f for instance $n"
  INST_DB[$n]="$(db_of "$f")"
  if grep -q '^INSTANCE_DISPOSABLE=1' "$f"; then INST_DISPOSABLE[$n]=1; else INST_DISPOSABLE[$n]=0; fi
  api="$(sed -n 's/^API_PORT=//p' "$f" | tail -n1)"
  INST_API[$n]="${api:-4002}"
done

running_services() {
  "$SYSTEMCTL" list-units --no-legend --plain --state=active 'bezgelor@*.service' 2>/dev/null | awk '{ print $1 }'
}

# -- Rollback of a failed run ---------------------------------------------------------------------

WORK=""
RESTORE_CONF=0 # postgresql.conf was changed
RESTORE_TARGET=0
cleanup() {
  [ -n "$WORK" ] && [ -d "$WORK" ] && rm -rf "$WORK"
  return 0
}
trap cleanup EXIT

# Put the files back as they were before this run.
restore_files() {
  if [ "$RESTORE_TARGET" = 1 ]; then
    if [ -f "$WORK/previous-target" ]; then
      install -m 0644 -o postgres -g postgres "$WORK/previous-target" "$TARGET"
    else
      rm -f "$TARGET"
    fi
    if [ -f "$WORK/previous-superseded" ]; then
      install -m 0644 -o postgres -g postgres "$WORK/previous-superseded" "$SUPERSEDED"
    fi
    RESTORE_TARGET=0
  fi
  if [ "$RESTORE_CONF" = 1 ]; then
    install -m 0644 -o postgres -g postgres "$WORK/postgresql.conf" "$PG_ETC/postgresql.conf"
    RESTORE_CONF=0
  fi
}

wait_for_postgres() {
  local deadline=$((SECONDS + RESTART_WAIT))
  while [ "$SECONDS" -lt "$deadline" ]; do
    if cluster_online && pg_isready -q -p "$PG_PORT"; then return 0; fi
    sleep 1
  done
  return 1
}

fail_and_restore() { # message: put the old files back, restart if Postgres is not up, report
  local why="$1"
  warn "$why"
  warn "putting the previous settings back"
  restore_files
  if ! pg_isready -q -p "$PG_PORT"; then
    "$SYSTEMCTL" restart "$PG_SERVICE" || true
    if wait_for_postgres; then
      warn "PostgreSQL is running again with the previous settings"
    else
      die 1 "CRITICAL: PostgreSQL did not start after the settings were put back: journalctl -u $PG_SERVICE -n 100; the log is /var/log/postgresql/postgresql-$PG_VERSION-$PG_CLUSTER.log"
    fi
  else
    pg postgres "SELECT pg_reload_conf()" >/dev/null || true
  fi
  die 1 "$why. The previous settings are back and PostgreSQL is running. Game servers were not started."
}

# -- 1. Checks (read only) ------------------------------------------------------------------------

step "Checks"
log "cluster:   PostgreSQL $PG_VERSION $PG_CLUSTER, port $PG_PORT, service $PG_SERVICE"
cluster_online || die 3 "the cluster is not online (pg_lsclusters)"

if [ "$ROLLBACK_MODE" = 0 ]; then
  [ -n "$CONF_SRC" ] && [ -f "$CONF_SRC" ] || die 3 "the settings file is not found; give it with --conf FILE"
  log "settings:  $CONF_SRC"
  bad="$(grep -n -v -E '^[[:space:]]*(#.*)?$|^[[:space:]]*[a-z_][a-z0-9_.]*[[:space:]]*=[[:space:]]*[^#[:space:]]' "$CONF_SRC" || true)"
  [ -z "$bad" ] || die 3 "lines of $CONF_SRC that are not 'name = value' or a comment: $bad"
  trailing="$(grep -n -E "^[[:space:]]*[a-z_][a-z0-9_.]*[[:space:]]*=[^'#]*[[:space:]]#" "$CONF_SRC" || true)"
  [ -z "$trailing" ] || die 3 "a setting has a comment on its own line's end; keep comments on lines of their own: $trailing"
  [ "$(settings_of "$CONF_SRC" | wc -l)" -ge 10 ] || die 3 "$CONF_SRC has fewer than 10 settings; is it the right file?"

  for lib in $(wanted_libs); do
    [ -f "$PG_LIB/$lib.so" ] || die 3 "the library $lib is not installed ($PG_LIB/$lib.so); install the postgresql-$PG_VERSION package"
  done
  [ -f "$PG_EXT/pg_stat_statements.control" ] || die 3 "the extension pg_stat_statements is not installed ($PG_EXT)"
fi

# include_dir must be on, or conf.d is ignored.
INCLUDE_OK=0
if grep -qE "^[[:space:]]*include_dir[[:space:]]*=[[:space:]]*'conf\.d'" "$PG_ETC/postgresql.conf"; then
  INCLUDE_OK=1
  log "include_dir: conf.d is on"
else
  log "include_dir: conf.d is NOT on in $PG_ETC/postgresql.conf; it will be added"
fi

if [ "$ROLLBACK_MODE" = 0 ]; then
  # Another file that sets shared_preload_libraries would override, or be overridden by, ours.
  others="$(grep -E "^[[:space:]]*shared_preload_libraries[[:space:]]*=[[:space:]]*'?[^'#[:space:]]" \
    "$PG_ETC/postgresql.conf" "$PG_ETC"/conf.d/*.conf "$PG_DATA/postgresql.auto.conf" 2>/dev/null |
    grep -v "^$TARGET:" | grep -v "^$SUPERSEDED:" || true)"
  [ -z "$others" ] || die 3 "shared_preload_libraries is set elsewhere, so this file's line would replace or be replaced by it; merge the libraries into $CONF_SRC by hand: $others"

  # postgresql.auto.conf (ALTER SYSTEM) beats every file.
  overrides=""
  while IFS=$'\t' read -r key _; do
    if grep -qE "^[[:space:]]*${key//./\\.}[[:space:]]*=" "$PG_DATA/postgresql.auto.conf" 2>/dev/null; then
      overrides="$overrides $key"
    fi
  done < <(settings_of "$CONF_SRC")
  [ -z "$overrides" ] || die 3 "ALTER SYSTEM already sets (postgresql.auto.conf beats conf.d):$overrides; RESET them first (ALTER SYSTEM RESET name)"
fi

# Validate a candidate in a staged copy of the configuration: nothing live is touched.
validate_in() { # config dir
  runuser -u postgres -- "$PG_BIN/postgres" -C shared_buffers -D "$PG_DATA" -c "config_file=$1/postgresql.conf" >/dev/null
}

WORK="$(mktemp -d /var/tmp/postgres-tune.XXXXXX)"
chmod 0755 "$WORK"

if [ "$ROLLBACK_MODE" = 0 ]; then
  stage="$WORK/stage"
  mkdir -p "$stage/conf.d"
  cp "$PG_ETC/postgresql.conf" "$stage/postgresql.conf"
  if [ "$INCLUDE_OK" = 0 ]; then printf "\ninclude_dir = 'conf.d'\n" >>"$stage/postgresql.conf"; fi
  cp "$CONF_SRC" "$stage/conf.d/$TARGET_NAME"
  for existing in "$PG_ETC"/conf.d/*.conf; do
    [ -f "$existing" ] || continue
    case "$(basename "$existing")" in "$TARGET_NAME" | "$SUPERSEDED_NAME") ;; *) cp "$existing" "$stage/conf.d/" ;; esac
  done
  chown -R postgres:postgres "$stage"
  if validate_in "$stage" 2>"$WORK/validate.err"; then
    log "validation: the settings pass postgres -C in a staged copy of the configuration"
  else
    sed 's/^/    /' "$WORK/validate.err" >&2
    die 3 "PostgreSQL rejects the settings file (above); nothing was changed"
  fi
fi

# What would change.
FILE_CHANGES=0
if [ "$ROLLBACK_MODE" = 0 ]; then
  if [ -f "$TARGET" ] && cmp -s "$CONF_SRC" "$TARGET"; then FILE_CHANGES=0; else FILE_CHANGES=1; fi
  [ ! -f "$SUPERSEDED" ] || FILE_CHANGES=1
  [ "$INCLUDE_OK" = 1 ] || FILE_CHANGES=1
fi

restart_reasons() { # the reasons Postgres has to restart for the settings in CONF_SRC (empty: none)
  local libs_now libs_want key value context now reasons=""
  libs_now="$(norm "$(show shared_preload_libraries)")"
  libs_want="$(norm "$(wanted_libs | tr ' ' ',')")"
  if [ "$ROLLBACK_MODE" = 1 ]; then
    [ -z "$libs_now" ] || reasons="shared_preload_libraries is '$libs_now' and is changed back"
    printf '%s' "$reasons"
    return
  fi
  if [ "$libs_now" != "$libs_want" ]; then reasons="shared_preload_libraries ('$libs_now' now)"; fi
  while IFS=$'\t' read -r key value; do
    [ "$key" != shared_preload_libraries ] || continue # compared above
    context="$(pg postgres "SELECT context FROM pg_settings WHERE name = '$key'" 2>/dev/null || true)"
    [ "$context" = postmaster ] || continue
    now="$(show "$key")"
    same_value "$value" "$now" || reasons="${reasons:+$reasons; }$key ($now now)"
  done < <(settings_of "$CONF_SRC")
  printf '%s' "$reasons"
}
RESTART_REASONS="$(restart_reasons)"

# Extensions: a missing one is a change too.
MISSING_EXT=()
if [ "$ROLLBACK_MODE" = 0 ]; then
  for n in "${INSTANCES[@]}"; do
    db="${INST_DB[$n]}"
    [ -n "$db" ] || continue
    exists="$(pg postgres "SELECT 1 FROM pg_database WHERE datname = '$db'" || true)"
    if [ "$exists" != 1 ]; then
      warn "instance $n: the database $db is not on this cluster; skipped"
      continue
    fi
    have="$(pg "$db" "SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements'" || true)"
    [ "$have" = 1 ] || MISSING_EXT+=("$db")
  done
fi

log "settings file:  $([ "$FILE_CHANGES" = 1 ] && echo 'to be installed' || echo 'already installed, unchanged')"
log "restart needed: ${RESTART_REASONS:-no}"
log "extension to create in: ${MISSING_EXT[*]:-nothing (present everywhere)}"
RUNNING="$(running_services | tr '\n' ' ')"
log "game servers running: ${RUNNING:-none}"

if [ "$ROLLBACK_MODE" = 1 ]; then
  if [ ! -f "$TARGET" ]; then
    log "nothing to roll back: $TARGET does not exist"
    exit 0
  fi
elif [ "$FILE_CHANGES" = 0 ] && [ -z "$RESTART_REASONS" ] && [ ${#MISSING_EXT[@]} -eq 0 ]; then
  log "already applied: no backup and no restart needed; verifying only"
  NOTHING_TO_DO=1
fi
NOTHING_TO_DO="${NOTHING_TO_DO:-0}"

# Refuse before changing anything when the game would be running through a restart.
if [ -n "$RESTART_REASONS" ] && [ -n "$RUNNING" ] && [ "$STOP_SERVICES" = 0 ]; then
  die 3 "Postgres has to restart ($RESTART_REASONS) and these are running: $RUNNING. Stop them first (systemctl stop bezgelor@NAME, a clean stop saves queued progress) or pass --stop-services. Nothing was changed."
fi

# -- 2. Backup ------------------------------------------------------------------------------------

BACKUP_FILES=()
newest_dump() { # instance
  local dir
  dir="$(
    # shellcheck disable=SC1090,SC1091
    (
      BACKUP_DIR=/var/backups/bezgelor
      [ -f "$CONF_DIR/backup.env" ] && . "$CONF_DIR/backup.env"
      [ -f "$CONF_DIR/$1.backup.env" ] && . "$CONF_DIR/$1.backup.env"
      printf '%s' "$BACKUP_DIR"
    )
  )"
  find "$dir/$1" -maxdepth 1 -name "$1-*.dump" -type f -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n1 | cut -d' ' -f2-
}

take_backup() { # instance
  local n="$1" started newest
  started="$(date +%s)"
  step "Backup of instance $n"
  if [ "$SKIP_OFFSITE" = 1 ]; then
    mkdir -p "$WORK/backupconf"
    for s in backup.env "$n.backup.env"; do
      if [ -f "$CONF_DIR/$s" ]; then
        grep -v '^[[:space:]]*BACKUP_COPY_COMMAND=' "$CONF_DIR/$s" >"$WORK/backupconf/$s" || true
      fi
    done
    log "local dump only (--skip-offsite-copy); copy it off the server afterwards"
    if ! env -u BACKUP_COPY_COMMAND CONF_DIR="$WORK/backupconf" ENV_FILE="$CONF_DIR/$n.env" "$BACKUP_TOOL" --instance "$n" dump; then
      die 1 "bezgelor-backup failed for instance $n; nothing was changed. Fix the backup first"
    fi
  else
    if ! "$BACKUP_TOOL" --instance "$n" dump; then
      die 1 "bezgelor-backup failed for instance $n; nothing was changed. Fix the backup first"
    fi
  fi
  newest="$(newest_dump "$n")"
  if [ -z "$newest" ] || [ "$(stat -c %Y "$newest")" -lt "$started" ]; then
    die 1 "bezgelor-backup reported success but there is no new dump for instance $n (newest: ${newest:-none}); nothing was changed"
  fi
  log "backup: $newest ($(du -h "$newest" | cut -f1))"
  BACKUP_FILES+=("$newest")
}

if [ "$ROLLBACK_MODE" = 0 ] && [ "$NOTHING_TO_DO" = 0 ]; then
  if [ "$DRY_RUN" = 1 ]; then
    for n in "${INSTANCES[@]}"; do
      if [ -z "${INST_DB[$n]}" ]; then
        log "[dry-run] instance $n has no database on this cluster: no backup"
      elif [ "${INST_DISPOSABLE[$n]}" = 1 ]; then
        log "[dry-run] instance $n is disposable: no backup"
      else
        log "[dry-run] $BACKUP_TOOL --instance $n dump$([ "$SKIP_OFFSITE" = 1 ] && echo ' (local only)')"
      fi
    done
  else
    [ -x "$BACKUP_TOOL" ] || die 1 "$BACKUP_TOOL is not installed; nothing was changed"
    for n in "${INSTANCES[@]}"; do
      if [ -z "${INST_DB[$n]}" ]; then
        log "instance $n has no database on this cluster: no backup"
      elif [ "${INST_DISPOSABLE[$n]}" = 1 ]; then
        log "instance $n is disposable (INSTANCE_DISPOSABLE=1): no backup"
      else
        take_backup "$n"
      fi
    done
  fi
fi

# -- 3. Install -----------------------------------------------------------------------------------

STOPPED=()
stop_services() {
  local unit
  for unit in $RUNNING; do
    log "stopping $unit (a clean stop saves queued progress)"
    act "$SYSTEMCTL" stop "$unit"
    STOPPED+=("$unit")
  done
}

if [ "$ROLLBACK_MODE" = 1 ]; then
  step "Rolling back"
  if [ -n "$RESTART_REASONS" ] && [ -n "$RUNNING" ]; then stop_services; fi
  if [ "$DRY_RUN" = 0 ]; then
    cp -p "$TARGET" "$WORK/previous-target"
    RESTORE_TARGET=1
  fi
  act rm -f "$TARGET"
elif [ "$NOTHING_TO_DO" = 0 ]; then
  step "Install"
  if [ "$FILE_CHANGES" = 1 ]; then
    if [ "$DRY_RUN" = 0 ]; then
      [ ! -f "$TARGET" ] || cp -p "$TARGET" "$WORK/previous-target"
      [ ! -f "$SUPERSEDED" ] || cp -p "$SUPERSEDED" "$WORK/previous-superseded"
      cp -p "$PG_ETC/postgresql.conf" "$WORK/postgresql.conf"
      RESTORE_TARGET=1
    fi
    if [ "$INCLUDE_OK" = 0 ]; then
      log "adding include_dir 'conf.d' to $PG_ETC/postgresql.conf"
      if [ "$DRY_RUN" = 0 ]; then
        RESTORE_CONF=1
        printf "\n# Settings files, added for Bezgelor (deploy/production/postgres-tune.sh)\ninclude_dir = 'conf.d'\n" >>"$PG_ETC/postgresql.conf"
      else
        log "[dry-run] append include_dir = 'conf.d' to $PG_ETC/postgresql.conf"
      fi
    fi
    act install -d -o postgres -g postgres -m 0755 "$PG_ETC/conf.d"
    [ ! -f "$SUPERSEDED" ] || {
      log "removing the superseded $SUPERSEDED"
      act rm -f "$SUPERSEDED"
    }
    log "installing $CONF_SRC as $TARGET"
    act install -m 0644 -o postgres -g postgres "$CONF_SRC" "$TARGET"
  else
    log "$TARGET is already the same: not touched"
  fi
fi

if [ "$DRY_RUN" = 0 ] && { [ "$ROLLBACK_MODE" = 1 ] || [ "$NOTHING_TO_DO" = 0 ]; }; then
  # The installed tree must pass too, and the running server must read it without an error.
  if [ "$ROLLBACK_MODE" = 0 ]; then
    validate_in "$PG_ETC" 2>"$WORK/validate.err" || {
      sed 's/^/    /' "$WORK/validate.err" >&2
      fail_and_restore "PostgreSQL rejects the installed configuration (above)"
    }
  fi
  pg postgres "SELECT pg_reload_conf()" >/dev/null || fail_and_restore "PostgreSQL did not accept a reload"
  sleep 1
  # A setting that needs a restart reads "setting could not be applied" until then: that is not an error.
  errors="$(pg postgres "SELECT name || ': ' || error FROM pg_file_settings WHERE error IS NOT NULL AND error <> 'setting could not be applied'" || true)"
  [ -z "$errors" ] || fail_and_restore "PostgreSQL reports errors in the settings: $errors"
  log "reload: accepted, no errors in pg_file_settings"
fi

# -- 4. Restart ---------------------------------------------------------------------------------

RESTARTED=no
if [ -n "$RESTART_REASONS" ]; then
  step "Restart of $PG_SERVICE"
  log "because: $RESTART_REASONS"
  if [ -n "$RUNNING" ] && [ "$STOP_SERVICES" = 1 ] && [ "$ROLLBACK_MODE" = 0 ]; then stop_services; fi
  if [ "$DRY_RUN" = 1 ]; then
    log "[dry-run] $SYSTEMCTL restart $PG_SERVICE, then wait for it to accept connections"
  else
    if [ -n "$(running_services)" ]; then
      fail_and_restore "a game server is running; refusing to restart Postgres under it"
    fi
    "$SYSTEMCTL" restart "$PG_SERVICE" || fail_and_restore "systemctl restart $PG_SERVICE failed"
    wait_for_postgres || fail_and_restore "PostgreSQL did not accept connections within ${RESTART_WAIT}s of the restart"
    RESTARTED=yes
    # The rollback of an earlier step must not undo a restart that worked.
    RESTORE_TARGET=0
    RESTORE_CONF=0
    log "PostgreSQL is back"
  fi
elif [ "$DRY_RUN" = 0 ]; then
  pending="$(pg postgres "SELECT string_agg(name, ', ') FROM pg_settings WHERE pending_restart" || true)"
  if [ -n "$pending" ]; then
    warn "settings wait for a restart that this run did not do: $pending. Stop the game servers and run this script again."
  fi
  RESTORE_TARGET=0
  RESTORE_CONF=0
fi

# -- 5. Extensions ------------------------------------------------------------------------------

if [ "$ROLLBACK_MODE" = 0 ]; then
  step "Extension pg_stat_statements"
  for n in "${INSTANCES[@]}"; do
    db="${INST_DB[$n]}"
    [ -n "$db" ] || continue
    if [ "$DRY_RUN" = 1 ]; then
      log "[dry-run] CREATE EXTENSION IF NOT EXISTS pg_stat_statements in $db"
    elif [ "$(pg postgres "SELECT 1 FROM pg_database WHERE datname = '$db'" || true)" = 1 ]; then
      if [[ " ${MISSING_EXT[*]:-} " == *" $db "* ]]; then
        pg "$db" "CREATE EXTENSION IF NOT EXISTS pg_stat_statements" >/dev/null || die 1 "CREATE EXTENSION failed in $db"
        log "$db: created pg_stat_statements $(pg "$db" "SELECT extversion FROM pg_extension WHERE extname = 'pg_stat_statements'")"
      else
        log "$db: pg_stat_statements $(pg "$db" "SELECT extversion FROM pg_extension WHERE extname = 'pg_stat_statements'") is already there"
      fi
    fi
  done
fi

# -- 6. Verify ----------------------------------------------------------------------------------

FAILURES=0
SUMMARY_SETTINGS=0
step "Verification"
if [ "$DRY_RUN" = 1 ]; then
  log "[dry-run] would read back every setting, the extension, auto_explain and the health of running servers"
elif [ "$ROLLBACK_MODE" = 1 ]; then
  if [ -e "$TARGET" ]; then
    log "FAIL: $TARGET still exists"
    FAILURES=$((FAILURES + 1))
  fi
  log "shared_preload_libraries is now '$(show shared_preload_libraries)'"
  log "the extension objects stay in the databases; remove them if wanted: DROP EXTENSION pg_stat_statements"
else
  while IFS=$'\t' read -r key value; do
    now="$(show "$key")"
    if same_value "$value" "$now"; then
      SUMMARY_SETTINGS=$((SUMMARY_SETTINGS + 1))
    else
      src="$(pg postgres "SELECT sourcefile || ':' || sourceline FROM pg_settings WHERE name = '$key'" 2>/dev/null || true)"
      log "FAIL: $key is '$now', the file says $value (set by ${src:-the default})"
      FAILURES=$((FAILURES + 1))
    fi
  done < <(settings_of "$CONF_SRC")
  log "settings read back and equal to the file: $SUMMARY_SETTINGS of $(settings_of "$CONF_SRC" | wc -l)"
  for n in "${INSTANCES[@]}"; do
    db="${INST_DB[$n]}"
    [ -n "$db" ] || continue
    if pg "$db" "SELECT count(*) FROM pg_stat_statements" >/dev/null 2>&1; then
      log "$db: pg_stat_statements answers"
    else
      log "FAIL: $db: pg_stat_statements is not usable (is it in shared_preload_libraries? has Postgres restarted?)"
      FAILURES=$((FAILURES + 1))
    fi
  done
  if [ -n "$(show auto_explain.log_min_duration)" ]; then
    log "auto_explain is loaded (log_min_duration $(show auto_explain.log_min_duration))"
  else
    log "FAIL: auto_explain is not loaded"
    FAILURES=$((FAILURES + 1))
  fi
fi

if [ "$DRY_RUN" = 0 ]; then
  for n in "${INSTANCES[@]}"; do
    [ -n "${INST_DB[$n]}" ] || continue # its database is not on this cluster
    if "$SYSTEMCTL" is-active --quiet "bezgelor@$n.service"; then
      deadline=$((SECONDS + HEALTH_WAIT))
      ok=0
      while [ "$SECONDS" -lt "$deadline" ]; do
        body="$(curl -fsS -m 5 "http://127.0.0.1:${INST_API[$n]}/health" 2>/dev/null || true)"
        if printf '%s' "$body" | grep -q '"database":{"status":"up"'; then
          ok=1
          break
        fi
        sleep 2
      done
      if [ "$ok" = 1 ]; then
        log "instance $n: /health reports the database up"
      else
        log "FAIL: instance $n: /health did not report the database up within ${HEALTH_WAIT}s"
        FAILURES=$((FAILURES + 1))
      fi
    else
      log "instance $n: stopped; the release step starts it, then check: curl -s http://127.0.0.1:${INST_API[$n]}/health"
    fi
  done
fi

# -- Summary --------------------------------------------------------------------------------------

step "Summary$([ "$DRY_RUN" = 1 ] && echo ' (dry run: nothing was changed)')"
log "mode:               $([ "$ROLLBACK_MODE" = 1 ] && echo rollback || echo apply)"
if [ "$ROLLBACK_MODE" = 1 ]; then
  file_state=removed
elif [ "$FILE_CHANGES" = 1 ]; then
  file_state=installed
else
  file_state=unchanged
fi
log "settings file:      $file_state  ($TARGET)"
log "postgres restarted: $RESTARTED${RESTART_REASONS:+  (needed because: $RESTART_REASONS)}"
log "backups:            ${BACKUP_FILES[*]:-none taken}"
log "game servers:       stopped by this run: ${STOPPED[*]:-none}; running: $(running_services | tr '\n' ' ')"
if [ ${#STOPPED[@]} -gt 0 ]; then
  log "                    start them with the release step, or: systemctl start ${STOPPED[*]}"
fi
if [ "$SKIP_OFFSITE" = 1 ] && [ ${#BACKUP_FILES[@]} -gt 0 ]; then
  log "off-server copy:    not done; run: ${BACKUP_TOOL%/*}/bezgelor-offsite put ${BACKUP_FILES[0]}"
fi
if [ "$FAILURES" -gt 0 ]; then
  log "result:             $FAILURES check(s) FAILED (above)"
  exit 2
fi
log "result:             ok"
