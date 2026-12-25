# shellcheck shell=sh
# The gateway to MCP servers in kind: it takes nothing without a turn token,
# learns of a server from the catalog of the hub, and only the hub reaches it.
# smoke.sh sources it; it defines `kube`.
fail() { echo "$1" >&2 && exit 1; }
server() { kube exec -i deployment/kumonren-hub -c hub -- /app/entrypoint.sh run server "$@"; }
refused="$(kube exec deployment/kumonren-hub -c hub -- wget -S -O /dev/null \
  --header 'mcp-method: tools/call' --header 'content-type: application/json' \
  --post-data '{}' http://127.0.0.1:3000/mcp 2>&1 || true)"
echo "$refused" | grep -q 'HTTP/1.1 401' || fail "a call without a token: $refused"
loads() { kube logs deployment/kumonren-hub -c mcp-gateway | grep -c 'loaded config from' || true; }
before="$(loads)"
published="$(echo '{"url":"http://smoke.invalid/mcp","protocol":"2026-07-28",
  "key":"shared",
  "description":"Smoke","tools":[{"name":"find","description":"Finds",
  "input_schema":{},"output_schema":{"type":"string"},"mode":"allow"}]}' |
  server publish local company smoke /dev/stdin)" || fail "no server was published"
case "$published" in
  *"smoke has "*) ;;
  *) fail "published: $published" ;;
esac
# An earlier run switched it off.
server on local company smoke >/dev/null || fail "the server was not switched on"
echo "key" | server key local company smoke x-key /dev/stdin >/dev/null ||
  fail "the key was not kept"
known=0
# The hub writes the file and the gateway reads it again.
for _ in $(seq 30); do
  if kube exec deployment/kumonren-hub -c hub -- grep -q smoke.invalid /gateway/config.json &&
    [ "$(loads)" -gt "$before" ]; then
    known=1
    break
  fi
  sleep 1
done
[ "$known" -eq 1 ] || fail "the gateway does not read of a new server"
server off local company smoke >/dev/null || fail "the server was not switched off"
address="$(kube get pods -l app.kubernetes.io/component=hub -o 'jsonpath={.items[0].status.podIP}')"
# The way to the hub is open to the engine, so the closed one says something.
kube exec deployment/kumonren-engine -- wget -q -T 5 -O /dev/null "http://$address:4000/healthz" ||
  fail "the engine does not reach the pod of the hub"
answer="$(kube exec deployment/kumonren-engine -- wget -S -T 5 -O /dev/null "http://$address:3000/mcp" 2>&1 || true)"
case "$answer" in
  *HTTP/*) fail "the engine reaches the gateway: $answer" ;;
esac
echo "ok: the gateway reads the servers of the catalog, takes no call without a token and only from the hub"
