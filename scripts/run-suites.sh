#!/usr/bin/env bash
#
# Run the SQL test suites, each against its OWN clean database.
#
# WHY ONE CLEAN DATABASE PER SUITE: the suites share a UUID space per file but
# NOT the schema — a handful assert schema-level facts (the anon surface is
# exactly sixteen) or take unfiltered global counts, so running them all on one
# database lets an earlier suite's leftovers pass or fail a later one. This is
# the gate before every push; it should not live in a scrollback.
#
# HOW (Step 19, 2 Dec 2026). The old gate ran `supabase db reset` (replay every
# migration plus seed, ~45 s) before EACH suite, and a suite itself takes about
# a second, so 177 suites took 3 to 4 hours. Now:
#
#   1. ONE `supabase db reset`, then wait for readiness (below).
#   2. TEMPLATE: copy that freshly reset `postgres` database, untouched, into
#      `studiior_tmpl` (CREATE DATABASE ... TEMPLATE postgres, as supabase_admin
#      inside the db container). Postgres refuses to copy a database anyone is
#      connected to, and pg_cron / pg_net / realtime / PostgREST are always
#      connected, so the build switches `postgres` to allow_connections=false,
#      terminates those sessions, copies, and switches it back. Switching back
#      is ALSO done by an EXIT trap: a failed build once left `postgres`
#      refusing every connection.
#   3. PARALLEL: every suite not in SERIAL_SUITES gets its own copy,
#      `s_<suite>`, made with CREATE DATABASE ... TEMPLATE studiior_tmpl, runs
#      against it, and the copy is dropped. Every suite still starts from a
#      byte-identical clean state: the template IS a just-reset database.
#      JOBS suites run at once (default: cores minus 1, capped at 4).
#   4. SERIAL: the suites in SERIAL_SUITES run alone, after the parallel batch,
#      each with the OLD full `supabase db reset` against `postgres` itself.
#
# If the template cannot be built, every suite falls back to the old full
# reset automatically. `--full-reset` forces that old path for every suite.
#
# THE SAME PROTECTION AS HOSTED (Decision 135 (a)): the app's connection loads
# safeupdate, which refuses a DELETE or UPDATE without a WHERE, inside functions
# too. psql as postgres does not, so "Send now" passed here and failed live.
# Every database a suite runs on therefore loads it (protect_db), and a suite
# that cannot get it FAILS rather than running without.
#
# DOCKER RESILIENCE: a copy that fails to create (the Docker "error running
# container" class of failure) is retried once; the progress line says so. A
# second failure is a FAILED suite, never a skipped one.
#
# WHY IT WAITS FOR READINESS: `supabase db reset` can return before the database
# is actually serving the replayed schema, and a suite that connects in that gap
# fails with "relation \"public.profiles\" does not exist" — a race, not a real
# failure. So every reset is checked for exit status AND then polled until
# `public.profiles` resolves.
#
#   ./scripts/run-suites.sh                    every suite in test/
#   ./scripts/run-suites.sh test/foo.sql …     only the named suites
#   ./scripts/run-suites.sh --full-reset       the old way: own reset each
#   ./scripts/run-suites.sh --jobs 2           override the parallelism
#
# Exit 0 only when every suite ran and passed; exit 1 if any reset or copy
# failed, any database never became ready, or any suite raised
# (ON_ERROR_STOP) or printed a FAIL line.

set -uo pipefail

# SERIAL GROUP — suites that touch something outside their own database, found
# by inspecting what each suite does (Step 19), not by guessing. They run
# alone, after the parallel batch, each on a full reset of `postgres`.
#
#   booking_concurrency_test.sql — its `\!` shell starts 50 psql workers with
#     the URL ".../54322/postgres" HARDCODED, so on a copy the workers book
#     against a different database and "0 of 50 reached the starting line";
#     it also opens 50 connections and writes a shared $TMPDIR log.
#
# Every other suite was checked for: `\!`, `\c`, `\o`, `\copy`, dblink,
# a hardcoded connection string outside comments, role DDL, ALTER SYSTEM,
# pg_terminate_backend, file reads/writes. None. `cron.job` reads and
# `net._http_response` inserts are per-database tables and stay in the copy.
# A suite that passes serially but fails in parallel is ADDED HERE, not skipped.
SERIAL_SUITES="booking_concurrency_test.sql"

DB="${STUDIIOR_LOCAL_DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
DB_BASE="${DB%/*}"                       # the URL without the database name
READY_TIMEOUT="${READY_TIMEOUT:-90}"     # seconds to wait for the schema after a reset
TEMPLATE_DB="studiior_tmpl"
# A PLAIN progress file, one line per suite AS IT COMPLETES, so a check running
# while the gate is in flight can `tail` it and say "41 of 177 done". Written
# and flushed per suite (>> is unbuffered), in completion order.
PROGRESS_LOG="${RUN_SUITES_PROGRESS:-/tmp/run-suites-progress.log}"
SUITE_LOG_DIR="${RUN_SUITES_LOGDIR:-/tmp/run-suites-logs}"
cd "$(dirname "$0")/.."

PROJECT_ID=$(sed -n 's/^project_id *= *"\(.*\)"/\1/p' supabase/config.toml | head -1)
CONTAINER="supabase_db_${PROJECT_ID}"

full_reset=0
cores=$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 2)
njobs=$((cores - 1)); [ "$njobs" -gt 4 ] && njobs=4; [ "$njobs" -lt 1 ] && njobs=1
args=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --full-reset) full_reset=1 ;;
    --jobs) shift; njobs="$1" ;;
    --jobs=*) njobs="${1#--jobs=}" ;;
    *) args+=("$1") ;;
  esac
  shift
done

# Suites to run: the arguments, or every file in test/.
if [ "${#args[@]}" -gt 0 ]; then
  suites=("${args[@]}")
else
  suites=(test/*.sql)
fi
total=${#suites[@]}
started_at=$(date +%s)

: > "$PROGRESS_LOG" 2>/dev/null || PROGRESS_LOG=/dev/null
rm -rf "$SUITE_LOG_DIR"; mkdir -p "$SUITE_LOG_DIR"
printf 'run-suites: 0/%d done — started %s\n' "$total" "$(date '+%H:%M:%S')" >> "$PROGRESS_LOG"
docker_mem=$(docker info --format "{{.MemTotal}}" 2>/dev/null); case "$docker_mem" in ""|*[!0-9]*) docker_mem=0 ;; esac
docker_cpu=$(docker info --format '{{.NCPU}}' 2>/dev/null || echo '?')
echo "run-suites: $total suites, Mac cores $cores, Docker ${docker_cpu} CPUs / $(( ${docker_mem:-0} / 1048576 )) MiB"

pass=0
fail=0
failed=()
retries=0

# One line per completed suite: "12/177  ok   test/foo.sql". An optional third
# argument is a note appended after the file (e.g. a copy retry).
progress() {
  local status="$1" file="$2" note="${3:-}" done=$((pass + fail))
  if [ -n "$note" ]; then
    printf '%d/%d  %-4s %s  (%s)\n' "$done" "$total" "$status" "$file" "$note" >> "$PROGRESS_LOG"
  else
    printf '%d/%d  %-4s %s\n' "$done" "$total" "$status" "$file" >> "$PROGRESS_LOG"
  fi
}

# Wait until psql can resolve public.profiles in `postgres`, or give up.
wait_ready() {
  local waited=0
  while [ "$waited" -lt "$READY_TIMEOUT" ]; do
    if [ "$(psql "$DB" -tAc "select to_regclass('public.profiles') is not null" 2>/dev/null)" = "t" ]; then
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done
  return 1
}

# Run as supabase_admin inside the db container (the superuser; `postgres` is not).
admin_sql() {
  docker exec -i "$CONTAINER" psql -q -X -U supabase_admin -d template1 -v ON_ERROR_STOP=1 "$@"
}

# Load what hosted's app connection loads, for every new connection to $1.
protect_db() {
  admin_sql -c "alter database \"$1\" set session_preload_libraries = supautils, safeupdate" >/dev/null 2>&1
  local said; said=$(psql "$DB_BASE/$1" -qtAX -c "create temp table p as select 1 as a; delete from p;" 2>&1)
  case "$said" in *"requires a WHERE clause"*) return 0 ;; esac
  return 1
}

# Never leave `postgres` closed, and never leave copies behind.
cleanup() {
  admin_sql -c "alter database postgres allow_connections true" >/dev/null 2>&1
  for d in $(psql "$DB" -tAc "select datname from pg_database where datname like 's\_%'" 2>/dev/null); do
    psql "$DB" -qtAc "drop database if exists \"$d\" with (force)" >/dev/null 2>&1
  done
  # Kill any worker still running if we were interrupted.
  jobs -p | xargs kill 2>/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The old path: full reset of `postgres`, readiness, run the suite against it.
# Prints the suite's result to stdout and bumps the counters.
run_full_reset() {
  local f="$1" name; name=$(basename "$f" .sql)
  if ! supabase db reset >"$SUITE_LOG_DIR/$name.reset.log" 2>&1; then
    echo "!!! RESET FAILED before $f — not run against a half-built database"
    tail -3 "$SUITE_LOG_DIR/$name.reset.log" | sed 's/^/    /'
    fail=$((fail + 1)); failed+=("$f"); progress "FAIL" "$f" "reset failed"; return
  fi
  if ! wait_ready; then
    echo "!!! DATABASE NEVER READY within ${READY_TIMEOUT}s before $f"
    fail=$((fail + 1)); failed+=("$f"); progress "FAIL" "$f" "never ready"; return
  fi
  if ! protect_db postgres; then
    echo "!!! SAFE UPDATE PROTECTION NOT LOADED before $f"
    fail=$((fail + 1)); failed+=("$f"); progress "FAIL" "$f" "no safeupdate"; return
  fi
  psql "$DB" -v ON_ERROR_STOP=1 -f "$f" >"$SUITE_LOG_DIR/$name.log" 2>&1
  if grep -qiE "ERROR:|FAIL " "$SUITE_LOG_DIR/$name.log"; then
    echo "!!! FAIL: $f"
    grep -iE "ERROR:|FAIL " "$SUITE_LOG_DIR/$name.log" | head -3 | sed 's/^/    /'
    fail=$((fail + 1)); failed+=("$f"); progress "FAIL" "$f"
  else
    echo "ok: $f"
    pass=$((pass + 1)); progress "ok" "$f"
  fi
}

# Build the template from a freshly reset `postgres`. Returns non-zero on any
# failure; the EXIT trap re-opens `postgres` whatever happens.
build_template() {
  local t0; t0=$(date +%s)
  echo "template: supabase db reset …"
  if ! supabase db reset >"$SUITE_LOG_DIR/_template.reset.log" 2>&1; then
    echo "template: reset FAILED"; tail -3 "$SUITE_LOG_DIR/_template.reset.log" | sed 's/^/    /'
    return 1
  fi
  wait_ready || { echo "template: database never ready"; return 1; }
  admin_sql >"$SUITE_LOG_DIR/_template.build.log" 2>&1 <<SQL
alter database postgres allow_connections false;
select count(pg_terminate_backend(pid)) from pg_stat_activity
 where datname = 'postgres' and pid <> pg_backend_pid();
select pg_sleep(0.3);
select count(pg_terminate_backend(pid)) from pg_stat_activity
 where datname = 'postgres' and pid <> pg_backend_pid();
update pg_database set datistemplate = false where datname = '$TEMPLATE_DB';
drop database if exists $TEMPLATE_DB;
create database $TEMPLATE_DB template postgres is_template true;
alter database postgres allow_connections true;
SQL
  local rc=$?
  admin_sql -c "alter database postgres allow_connections true" >/dev/null 2>&1
  if [ "$rc" -ne 0 ]; then
    echo "template: build FAILED"; tail -3 "$SUITE_LOG_DIR/_template.build.log" | sed 's/^/    /'
    return 1
  fi
  wait_ready || { echo "template: postgres not serving after build"; return 1; }
  local secs=$(( $(date +%s) - t0 ))
  echo "template: $TEMPLATE_DB built in ${secs}s"
  printf 'template: %s built in %ds (reset + copy)\n' "$TEMPLATE_DB" "$secs" >> "$PROGRESS_LOG"
  return 0
}

# One suite on its own copy, in the background. Writes "<status>|<note>" to
# $SUITE_LOG_DIR/<name>.result; the full output goes to <name>.log.
run_on_copy() {
  local f="$1" name db note="" status
  trap - EXIT INT TERM
  name=$(basename "$f" .sql); db="s_${name}"
  psql "$DB" -qtAc "drop database if exists \"$db\" with (force)" >/dev/null 2>&1
  if ! psql "$DB" -qtAc "create database \"$db\" template $TEMPLATE_DB" >"$SUITE_LOG_DIR/$name.copy.log" 2>&1; then
    note="copy retried once"
    sleep 2
    psql "$DB" -qtAc "drop database if exists \"$db\" with (force)" >/dev/null 2>&1
    if ! psql "$DB" -qtAc "create database \"$db\" template $TEMPLATE_DB" >>"$SUITE_LOG_DIR/$name.copy.log" 2>&1; then
      echo "COPY|copy failed twice" > "$SUITE_LOG_DIR/$name.result"
      return
    fi
  fi
  if ! protect_db "$db"; then
    psql "$DB" -qtAc "drop database if exists \"$db\" with (force)" >/dev/null 2>&1
    echo "FAIL|safeupdate protection not loaded" > "$SUITE_LOG_DIR/$name.result"
    return
  fi
  psql "$DB_BASE/$db" -v ON_ERROR_STOP=1 -f "$f" >"$SUITE_LOG_DIR/$name.log" 2>&1
  if grep -qiE "ERROR:|FAIL " "$SUITE_LOG_DIR/$name.log"; then status=FAIL; else status=ok; fi
  psql "$DB" -qtAc "drop database if exists \"$db\" with (force)" >/dev/null 2>&1
  echo "$status|$note" > "$SUITE_LOG_DIR/$name.result"
}

# Collect a finished background suite: print, count, progress line.
collect() {
  local f="$1" name res status note
  name=$(basename "$f" .sql)
  res=$(cat "$SUITE_LOG_DIR/$name.result" 2>/dev/null || echo "FAIL|worker died")
  status="${res%%|*}"; note="${res#*|}"
  [ -n "$note" ] && case "$note" in *retried*) retries=$((retries + 1)) ;; esac
  case "$status" in
    ok)
      echo "ok: $f${note:+  ($note)}"
      pass=$((pass + 1)); progress "ok" "$f" "$note" ;;
    COPY)
      retries=$((retries + 1))
      echo "!!! COPY FAILED before $f — retried once, not run"
      tail -3 "$SUITE_LOG_DIR/$name.copy.log" | sed 's/^/    /'
      fail=$((fail + 1)); failed+=("$f"); progress "FAIL" "$f" "$note" ;;
    *)
      echo "!!! FAIL: $f${note:+  ($note)}"
      grep -iE "ERROR:|FAIL " "$SUITE_LOG_DIR/$name.log" 2>/dev/null | head -3 | sed 's/^/    /'
      fail=$((fail + 1)); failed+=("$f"); progress "FAIL" "$f" "$note" ;;
  esac
}

is_serial() {
  case " $SERIAL_SUITES " in *" $(basename "$1") "*) return 0 ;; esac
  return 1
}

# Missing files fail up front.
present=()
for f in "${suites[@]}"; do
  if [ ! -f "$f" ]; then
    echo "!!! MISSING: $f"
    fail=$((fail + 1)); failed+=("$f"); progress "MISS" "$f"
  else
    present+=("$f")
  fi
done

if [ "$full_reset" -eq 0 ] && ! build_template; then
  echo "template: falling back to a full reset per suite"
  printf 'template: build failed — falling back to --full-reset\n' >> "$PROGRESS_LOG"
  full_reset=1
fi

if [ "$full_reset" -eq 1 ]; then
  echo "mode: full reset per suite"
  for f in ${present[@]+"${present[@]}"}; do run_full_reset "$f"; done
else
  parallel=(); serial=()
  for f in ${present[@]+"${present[@]}"}; do
    if is_serial "$f"; then serial+=("$f"); else parallel+=("$f"); fi
  done
  echo "mode: template copies, $njobs at once; ${#parallel[@]} parallel, ${#serial[@]} serial"
  printf 'mode: %d at once; %d parallel, %d serial (%s)\n' "$njobs" "${#parallel[@]}" "${#serial[@]}" "$SERIAL_SUITES" >> "$PROGRESS_LOG"

  # A tiny worker pool (bash 3.2 on macOS has no `wait -n`): slot_pid[i] /
  # slot_file[i] hold what each slot is running; poll for finished ones.
  slot_pid=(); slot_file=()
  for ((i = 0; i < njobs; i++)); do slot_pid[i]=0; slot_file[i]=""; done
  next=0; running=0; n_par=${#parallel[@]}
  while [ "$next" -lt "$n_par" ] || [ "$running" -gt 0 ]; do
    for ((i = 0; i < njobs; i++)); do
      if [ "${slot_pid[i]}" -ne 0 ] && ! kill -0 "${slot_pid[i]}" 2>/dev/null; then
        wait "${slot_pid[i]}" 2>/dev/null
        collect "${slot_file[i]}"
        slot_pid[i]=0; slot_file[i]=""; running=$((running - 1))
      fi
      if [ "${slot_pid[i]}" -eq 0 ] && [ "$next" -lt "$n_par" ]; then
        f="${parallel[next]}"; next=$((next + 1))
        run_on_copy "$f" &
        slot_pid[i]=$!; slot_file[i]="$f"; running=$((running + 1))
      fi
    done
    sleep 0.2
  done

  for f in ${serial[@]+"${serial[@]}"}; do run_full_reset "$f"; done
fi

secs=$(( $(date +%s) - started_at ))
wall=$(printf '%dm%02ds' $((secs / 60)) $((secs % 60)))
printf 'run-suites: %d/%d done — %d clean, %d failed — wall %s, copy retries %d\n' \
  "$((pass + fail))" "$total" "$pass" "$fail" "$wall" "$retries" >> "$PROGRESS_LOG"
echo "=== $pass clean, $fail failed — wall $wall, copy retries $retries ==="
if [ "$fail" -gt 0 ]; then
  printf 'FAILED: %s\n' "${failed[*]}"
  exit 1
fi
