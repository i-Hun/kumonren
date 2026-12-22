#!/bin/bash
# Checks real sandboxes through the launcher: what a command may do, what it
# may not, and that files survive a stop and a crash.
set -euo pipefail
cd "$(dirname "$0")"
. ./.env
one="smoke-$(date +%s)" two="smoke-$(date +%s)-b"
api() { # METHOD PATH [BODY]: prints the body and the status
  curl -sS -m 120 -w ' %{http_code}' -X "$1" "http://127.0.0.1:4100/v1/sandboxes/$2" \
    -H "authorization: Bearer ${token:-$LAUNCHER_TOKEN}" -H "content-type: application/json" -d "${3:-{\}}"
}
run() { # NAME SECONDS COMMAND: prints the answer of the launcher
  api POST "$1/commands" "$(jq -nc --arg c "$3" --argjson s "$2" '{command: $c, timeout_seconds: $s}')"
}
out() { run "$one" 30 "$1" | sed 's/ 200$//' | jq -r .output; }
expect() { # WHAT WANTED GOT
  [ "$2" = "$3" ] || { echo "$1: expected '$2', got '$3'" >&2; exit 1; }
  echo "ok: $1"
}
refused() { # WHAT COMMAND: the command must fail inside the sandbox
  expect "$1" no "$(out "($2) >/dev/null 2>&1 && echo yes || echo no" | grep . | tail -1)"
}
trap 'api DELETE "$one" >/dev/null; api DELETE "$two" >/dev/null' EXIT

expect "a foreign token" '{"error":"unauthorized"} 401' "$(token=wrong api GET "$one")"
expect "nothing there yet" '{"state":"absent"} 200' "$(api GET "$one")"
expect "a command without a sandbox" '{"error":"not_running"} 409' "$(run "$one" 5 true)"
expect "start" ' 204' "$(api PUT "$one")"
# An empty ListSandboxes straight to OpenShell, as any program here could send.
direct="$(printf '\0\0\0\0\0' | curl -skS -m 10 --http2 -D - -o /dev/null --data-binary @- \
  -H 'content-type: application/grpc' -H 'te: trailers' \
  https://127.0.0.1:17670/openshell.v1.OpenShell/ListSandboxes | tr -d '\r' | sed -n 's/^grpc-status: //p')"
expect "OpenShell without a certificate" 16 "$direct"
expect "start again" ' 204' "$(api PUT "$one")"
expect "running" '{"state":"running"} 200' "$(api GET "$one")"

expect "output and exit code" '{"exit_code":3,"timed_out":false,"cut":false,"output":"привет\nerr\n"} 200' \
  "$(run "$one" 10 'echo привет; echo err >&2; exit 3')"
expect "a hanging command" 'true' "$(run "$one" 2 'sleep 60' | sed 's/ 200$//' | jq .timed_out)"
SECONDS=0
expect "a program left behind" started "$(out 'sleep 25 & echo started')"
[ "$SECONDS" -lt 10 ] || { echo "a program left behind holds the answer" >&2; exit 1; }
expect "endless output" 'true 200000' "$(run "$one" 20 yes | sed 's/ 200$//' | jq -r '"\(.cut) \(.output | length)"')"

expect "an ordinary user" 10001 "$(out 'id -u')"
expect "no capabilities" 0000000000000000 "$(out "awk '/CapEff/ {print \$2}' /proc/self/status")"
expect "own files" yes "$(out 'echo kept > ~/file && cat ~/file >/dev/null && echo yes')"
expect "tools for the checks below" yes "$(out 'curl --version >/dev/null && python3 -c "b = bytearray(200 << 20)" && echo yes')"
refused "system files stay as they are" 'touch /usr/x || touch /etc/x || touch /var/x || touch /x'
refused "no Docker socket" 'test -e /var/run/docker.sock || test -e /run/docker.sock'
refused "no secrets of ours" 'env | grep -E "TOKEN|PASSWORD|SECRET|DATABASE"'
for address in http://hub:4000/healthz http://172.17.0.1:4100/healthz http://127.0.0.1:17670 \
  http://host.docker.internal:4000 http://169.254.169.254/ https://example.com/; do
  refused "no way to $address" "curl -sS -m 4 --noproxy '*' $address || curl -sSf -m 4 $address"
done
refused "memory limit" 'python3 -c "b = bytearray(3 << 30)"'
refused "process limit" 'python3 -c "
import subprocess
running = [subprocess.Popen([\"sleep\", \"5\"]) for _ in range(1000)]"'
expect "it still answers" fine "$(out 'sleep 6; echo fine')"

expect "another sandbox" ' 204' "$(api PUT "$two")"
expect "files of another agent" '' "$(run "$two" 10 'cat ~/file 2>/dev/null' | sed 's/ 200$//' | jq -r .output)"

expect "stop" ' 204' "$(api POST "$one/stop")"
expect "start after a stop" ' 204' "$(api PUT "$one")"
expect "files survive a stop" kept "$(out 'cat ~/file')"

container="$(docker ps --format '{{.Names}}' | grep -- "$one" | grep -v supervisor | head -1)"
docker kill "$container" >/dev/null
sleep 3
expect "start after a crash" ' 204' "$(api PUT "$one")"
expect "files survive a crash" kept "$(out 'cat ~/file')"

docker compose restart openshell >/dev/null 2>&1
for _ in 1 2 3 4 5 6; do [ "$(api PUT "$one")" = ' 204' ] && break; sleep 2; done
expect "files survive a restart of the gateway" kept "$(out 'cat ~/file')"

expect "remove" ' 204' "$(api DELETE "$one")"
for _ in 1 2 3 4 5 6 7 8 9 10; do [ "$(api GET "$one")" = '{"state":"absent"} 200' ] && break; sleep 1; done
expect "start from nothing" ' 204' "$(api PUT "$one")"
expect "removed files are gone" '' "$(out 'cat ~/file 2>/dev/null')"
echo "sandbox smoke: ok"
