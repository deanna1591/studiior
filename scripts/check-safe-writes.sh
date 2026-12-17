#!/usr/bin/env bash
#
# Decision 135 (a): no DELETE or UPDATE without a WHERE. The app's connection
# loads safeupdate, which refuses one even inside a function, so "Send now" on
# the Push page failed live while every suite passed. This fails on any.
#
#   ./scripts/check-safe-writes.sh          fail on anything not excepted
#   ./scripts/check-safe-writes.sh --list   print every exception in use
#
# Three halves of the same rule: the functions in the LIVE local database (run
# it after supabase db reset), the migrations and seed, and app code (a
# supabase .delete() or .update() call with no filter, and SQL in a string).
# Exceptions: scripts/safe-writes-allow.txt, "where | statement  # reason". An
# entry pins the exact statement, and one that matches nothing fails too.
# A dynamic statement is read when its text sits in the EXECUTE itself.

set -uo pipefail
cd "$(dirname "$0")/.."
exec python3 scripts/check-safe-writes.py "$@"
