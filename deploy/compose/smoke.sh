#!/bin/sh
# Sends one message twice to the running hub: stored once, replayed once.
# Then sends a text that PostgreSQL cannot store: refused, not an error 500.
set -eu
cd "$(dirname "$0")"
. ./.env
send() {
  curl -fsS "http://127.0.0.1:4000/api/v1/sessions/$1/messages" \
    -H "authorization: Bearer $KUMOREN_TOKEN" -H "idempotency-key: first" \
    -H "content-type: application/json" -d '{"text":"Hello"}'
}
session="smoke-$(date +%s)"
first="$(send "$session")"
second="$(send "$session")"
[ "$first" = '{"sequence":1,"replayed":false}' ] || { echo "first: $first" >&2; exit 1; }
[ "$second" = '{"sequence":1,"replayed":true}' ] || { echo "second: $second" >&2; exit 1; }
refused="$(curl -sS -w ' %{http_code}' "http://127.0.0.1:4000/api/v1/sessions/$session/messages" \
  -H "authorization: Bearer $KUMOREN_TOKEN" -H "idempotency-key: null" \
  -H "content-type: application/json" -d '{"text":"a\u0000b"}')"
[ "$refused" = '{"error":"null_character"} 422' ] || { echo "null: $refused" >&2; exit 1; }
echo "smoke: ok"
