#!/usr/bin/env bash
# Decision 123 (4): the live check in every gate. Clears the public_schedule
# cache for one studio BY SLUG (the cache has no studio_id column), then calls
# the embed endpoint cold, as anon, with the publishable key only. HTTP 200 in
# under 1.5 s, twice, or it exits non-zero and the gate stops.
#
#   scripts/live-check.sh [slug]          default: reformcollective
set -uo pipefail
SLUG="${1:-reformcollective}"
LIMIT="1.5"
cd "$(dirname "$0")/.."
REF=$(cat supabase/.temp/project-ref 2>/dev/null) || { echo "live-check: not linked"; exit 2; }
KEY=$(supabase projects api-keys --project-ref "$REF" -o json 2>/dev/null \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(k["api_key"] for k in d if k.get("name")=="anon"))') \
  || { echo "live-check: could not read the publishable key"; exit 2; }
fail=0
for i in 1 2; do
  out=$(supabase db query --linked "delete from public_schedule_cache where slug = '$SLUG' returning slug;" 2>&1)
  if echo "$out" | grep -qi '"error"\|ERROR:'; then echo "live-check: cache clear failed: $out"; exit 2; fi
  res=$(curl -s -o /tmp/live-check-body.json -w "%{http_code} %{time_total}" -X POST \
    "https://$REF.supabase.co/rest/v1/rpc/public_schedule" \
    -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
    -d "{\"p_slug\":\"$SLUG\"}")
  code=${res%% *}; t=${res##* }
  found=$(python3 -c 'import json; print(json.load(open("/tmp/live-check-body.json")).get("found"))' 2>/dev/null)
  echo "call $i (cold, cache cleared): HTTP $code in ${t}s, found=$found"
  if [ "$code" != "200" ] || [ "$found" != "True" ] || ! python3 -c "import sys; sys.exit(0 if float('$t') < $LIMIT else 1)"; then fail=1; fi
done
if [ $fail -ne 0 ]; then echo "LIVE CHECK FAILED: STOP and report."; exit 1; fi
echo "LIVE CHECK OK"
