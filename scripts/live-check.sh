#!/usr/bin/env bash
# Decision 123 (4): the live check in every gate. Twice, it:
#   1. clears the public_schedule cache for one studio BY SLUG (the cache has no
#      studio_id column), then times the cold build ON THE SERVER as anon, with
#      hosted's 3 s statement_timeout (EXPLAIN ANALYZE execution time);
#   2. clears the cache again and calls the embed endpoint cold over HTTP, as
#      anon, with the publishable key only.
# It passes only when every HTTP call is 200 with found=true, every server-side
# cold build is under 1.0 s, and every wall time is under 2.5 s. The wall-time
# bar is loose on purpose: the check runs from a Mac in the US, so each call
# pays the US-to-Singapore round trip and a fresh TLS handshake (every curl is
# its own process). The server-side time is the real bar on the database work.
#
#   scripts/live-check.sh [slug]          default: reformcollective
set -uo pipefail
SLUG="${1:-reformcollective}"
SERVER_LIMIT_MS="1000"
WALL_LIMIT_S="2.5"
cd "$(dirname "$0")/.."
REF=$(cat supabase/.temp/project-ref 2>/dev/null) || { echo "live-check: not linked"; exit 2; }
KEY=$(supabase projects api-keys --project-ref "$REF" -o json 2>/dev/null \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(k["api_key"] for k in d if k.get("name")=="anon"))') \
  || { echo "live-check: could not read the publishable key"; exit 2; }
BODY=$(mktemp)
trap 'rm -f "$BODY"' EXIT

clear_cache() {
  local out
  out=$(supabase db query --linked "delete from public_schedule_cache where slug = '$SLUG' returning slug;" 2>&1)
  if echo "$out" | grep -qi '"error"\|ERROR:'; then echo "live-check: cache clear failed: $out"; exit 2; fi
}

lt() { python3 -c "import sys; sys.exit(0 if float('$1') < float('$2') else 1)"; }

fail=0
# Decision 123 (c): one untimed warm-up call per host before anything is timed,
# so the first timed round does not pay the Mac's cold connection. Output is
# thrown away and a warm-up never fails the check. Every timed round below still
# clears the cache first, so the warm-up cannot leave it warm for a timed call.
supabase db query --linked "select 1;" >/dev/null 2>&1 || true
curl -s -o /dev/null -X POST "https://$REF.supabase.co/rest/v1/rpc/public_schedule" \
  -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d "{\"p_slug\":\"$SLUG\"}" || true
echo "warm-up: one untimed call each to the database and the REST endpoint (not timed)"

for i in 1 2; do
  # Server side: one transaction clears the cache and builds cold as anon.
  ms=$(supabase db query --linked --output-format json "
begin;
delete from public_schedule_cache where slug = '$SLUG';
set local role anon;
set local statement_timeout = '3s';
explain (analyze, format json) select public_schedule('$SLUG');
commit;" 2>/dev/null | python3 -c 'import re,sys; m=re.findall(r"Execution Time[^0-9]*([0-9.]+)", sys.stdin.read()); print(m[0] if m else "")')
  if [ -z "$ms" ]; then echo "server $i: could not time the cold build"; fail=1;
  else
    echo "server $i (cold build as anon, 3 s timeout): ${ms} ms"
    lt "$ms" "$SERVER_LIMIT_MS" || fail=1
  fi

  # Over HTTP, cold again.
  clear_cache
  res=$(curl -s -o "$BODY" -w "%{http_code} %{time_total} %{time_appconnect} %{num_connects}" -X POST \
    "https://$REF.supabase.co/rest/v1/rpc/public_schedule" \
    -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
    -d "{\"p_slug\":\"$SLUG\"}")
  read -r code t tls conns <<<"$res"
  found=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("found"))' "$BODY" 2>/dev/null)
  echo "call $i (cold, cache cleared): HTTP $code in ${t}s, found=$found, new connections=$conns, TLS done at ${tls}s"
  if [ "$code" != "200" ] || [ "$found" != "True" ] || ! lt "$t" "$WALL_LIMIT_S"; then fail=1; fi
done

# Decision 126 (9): the class sheet's one call, timed on hosted for one Reform
# class, as a Reform member, inside a transaction that is rolled back (no member
# password or token is used; the role and claims are set in the transaction).
# The bar is 400 ms of server time. A wall time from the Mac needs a member's
# own token over HTTP, which this check does not hold, so it is not measured.
SHEET_LIMIT_MS="400"
for i in 1 2; do
  sms=$(supabase db query --linked --output-format json "
begin;
select set_config('request.jwt.claims', json_build_object('sub', m.user_id, 'role', 'authenticated')::text, true)
  from members m join studios s on s.id = m.studio_id
 where s.slug = '$SLUG' and m.user_id is not null and m.deleted_at is null
   and not exists (select 1 from studio_staff ss where ss.user_id = m.user_id)
 order by m.created_at limit 1;
select set_config('sheet.occ', (select o.id::text from class_occurrences o join studios s on s.id = o.studio_id
  where s.slug = '$SLUG' and o.status = 'scheduled' and not o.is_private and o.starts_at > now()
  order by o.starts_at limit 1), true);
set local role authenticated;
set local statement_timeout = '8s';
explain (analyze, format json) select member_class_sheet(current_setting('sheet.occ')::uuid);
rollback;" 2>/dev/null | python3 -c 'import re,sys; m=re.findall(r"Execution Time[^0-9]*([0-9.]+)", sys.stdin.read()); print(m[0] if m else "")')
  if [ -z "$sms" ]; then echo "sheet $i: could not time member_class_sheet"; fail=1;
  else
    echo "sheet $i (member_class_sheet as a Reform member, server): ${sms} ms"
    lt "$sms" "$SHEET_LIMIT_MS" || fail=1
  fi
done
if [ $fail -ne 0 ]; then echo "LIVE CHECK FAILED: STOP and report."; exit 1; fi
echo "LIVE CHECK OK (server < ${SERVER_LIMIT_MS} ms, wall < ${WALL_LIMIT_S} s, class sheet < ${SHEET_LIMIT_MS} ms)"
