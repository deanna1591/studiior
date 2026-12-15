#!/usr/bin/env bash
#
# Decision 143: every list of dated items is ordered by its start time, then a
# unique id. Coaches saw 1:00 PM above 10:00 AM because a screen sorted on the
# time as written; two classes at one start could swap because SQL stopped at
# the start time. This fails on either.
#
#   ./scripts/check-list-order.sh          fail on anything new
#   ./scripts/check-list-order.sh --list   print every finding and its reason
#
# SQL half: the newest definitions in the LIVE local database (run it after
# supabase db reset). Client half: app, components, lib and the website embed.
# Exceptions: scripts/list-order-allow.txt, "function | order by  # reason".
# An entry pins the exact ORDER BY, so editing that line brings it back here.
# Not seen: string_agg lists, and dynamic SQL.

set -uo pipefail
cd "$(dirname "$0")/.."
exec python3 scripts/check-list-order.py "$@"
