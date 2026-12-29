#!/bin/sh
# Sends one message twice to the running hub: stored once, replayed once, and
# its turn is opened.
# Then sends a text that PostgreSQL cannot store: refused, not an error 500.
# deploy/compose/smoke.sh and deploy/kind/smoke.sh run it.
set -eu
: "${KUMONREN_URL:?}" "${KUMONREN_TOKEN:?}"
send() {
  curl -fsS "$KUMONREN_URL/api/v1/sessions/$1/messages" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H "idempotency-key: first" \
    -H "content-type: application/json" -d '{"text":"Hello"}'
}
session="smoke-$(date +%s)"
first="$(send "$session")"
second="$(send "$session")"
[ "$first" = '{"sequence":1,"replayed":false}' ] || { echo "first: $first" >&2; exit 1; }
[ "$second" = '{"sequence":1,"replayed":true}' ] || { echo "second: $second" >&2; exit 1; }
refused="$(curl -sS -w ' %{http_code}' "$KUMONREN_URL/api/v1/sessions/$session/messages" \
  -H "authorization: Bearer $KUMONREN_TOKEN" -H "idempotency-key: null" \
  -H "content-type: application/json" -d '{"text":"a\u0000b"}')"
[ "$refused" = '{"error":"null_character"} 422' ] || { echo "null: $refused" >&2; exit 1; }
state="$(curl -fsS "$KUMONREN_URL/api/v1/sessions/$session" \
  -H "authorization: Bearer $KUMONREN_TOKEN")"
case "$state" in
  *'"turn_id"'*) ;;
  *) echo "session: $state" >&2; exit 1 ;;
esac
echo "smoke: ok"
