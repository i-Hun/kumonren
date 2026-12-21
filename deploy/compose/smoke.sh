#!/bin/sh
# Sends one message twice to the running hub: stored once, replayed once.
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
echo "smoke: ok"
