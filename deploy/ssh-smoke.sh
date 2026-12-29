#!/bin/bash
# The launcher with SANDBOX_DRIVER=ssh against a host with sshd in a container:
# what a command may do, what it may not, and what a stop does. The container
# needs user namespaces for its ordinary user. Where the kernel of the Docker
# host bars them (Ubuntu 23.10 and later), allow them for this check.
set -euo pipefail
cd "$(dirname "$0")/.."
net=kumonren-ssh-smoke host=kumonren-ssh-host launcher=kumonren-ssh-launcher
root=/var/lib/kumonren-sandboxes
work="$(mktemp -d)"
leave() {
  docker rm -f "$host" "$launcher" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap leave EXIT
docker build -q -f deploy/ssh/host.Dockerfile -t "$host" . >/dev/null
docker build -q -f deploy/app.Dockerfile --build-arg APP=launcher \
  -t "$launcher" . >/dev/null
docker network create "$net" >/dev/null
# What a machine of its own allows and a container by default does not.
docker run -d --name "$host" --network "$net" --security-opt seccomp=unconfined \
  --security-opt apparmor=unconfined --security-opt systempaths=unconfined \
  "$host" >/dev/null
for _ in {1..20}; do
  docker exec "$host" test -s /etc/ssh/ssh_host_ed25519_key.pub && break
  sleep 0.5
done
docker exec "$host" ssh-keygen -q -t ed25519 -N '' -f /tmp/id
docker exec "$host" install -o kumonren -g kumonren -m 600 \
  /tmp/id.pub /home/kumonren/.ssh/authorized_keys
mkdir "$work/keys"
docker cp "$host:/tmp/id" "$work/keys/id_ed25519"
host_key="$(docker exec "$host" ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub |
  cut -d' ' -f2)"
# The launcher runs as a user of its own and has to read the throwaway key.
chmod 755 "$work" "$work/keys"
chmod 644 "$work"/keys/*
token="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
serve() {
  docker rm -f "$launcher" >/dev/null 2>&1 || true
  docker run -d --name "$launcher" --network "$net" -p 127.0.0.1:4199:4100 \
    -v "$work/keys:/ssh:ro" -e LAUNCHER_TOKEN="$token" \
    -e KUMONREN_HUB_URL=http://hub:4000 -e SANDBOX_DRIVER=ssh \
    -e SANDBOX_SSH_HOST="$host" -e SANDBOX_SSH_USER=kumonren \
    -e SANDBOX_SSH_KEYS=/ssh -e SANDBOX_SSH_HOST_KEY="$host_key" \
    "$launcher" >/dev/null
  for _ in {1..40}; do
    curl -fsS -m 10 http://127.0.0.1:4199/readyz >/dev/null 2>&1 && return
    sleep 0.5
  done
  docker logs "$launcher" >&2
  echo "the launcher is not ready" >&2
  exit 1
}

api() { # METHOD PATH [BODY]: prints the body and the status
  curl -sS -m 120 -w ' %{http_code}' -X "$1" \
    "http://127.0.0.1:4199/v1/sandboxes/$2" \
    -H "authorization: Bearer $token" -H "content-type: application/json" \
    -d "${3:-}"
}
run() { # NAME SECONDS COMMAND: prints the answer of the launcher
  api POST "$1/commands" \
    "$(jq -nc --arg c "$3" --argjson s "$2" '{command: $c, timeout_seconds: $s}')"
}
out() { run one 30 "$1" | sed 's/ 200$//' | jq -r .output; }
expect() { # WHAT WANTED GOT
  [ "$2" = "$3" ] || { echo "$1: expected '$2', got '$3'" >&2; exit 1; }
  echo "ok: $1"
}
refused() { # WHAT COMMAND: the command must fail inside the sandbox
  expect "$1" no "$(out "($2) >/dev/null 2>&1 && echo yes || echo no" | grep . | tail -1)"
}
running='cat /proc/[0-9]*/cmdline 2>/dev/null | tr "\0" " "'

serve
expect "nothing there yet" '{"state":"absent"} 200' "$(api GET one)"
expect "a command without a sandbox" '{"error":"not_running"} 409' "$(run one 5 true)"
expect "start" ' 204' "$(api PUT one)"
expect "start again" ' 204' "$(api PUT one)"
expect "running" '{"state":"running"} 200' "$(api GET one)"

expect "output and exit code" \
  '{"exit_code":3,"timed_out":false,"cut":false,"output":"привет\nerr\n"} 200' \
  "$(run one 10 'echo привет; echo err >&2; exit 3')"
expect "quotes" "a'b \"c\" \$d" "$(out "printf %s \"a'b \\\"c\\\" \\\$d\"")"
expect "a command of 90 KB" fine "$(out "echo fine #$(head -c 90000 /dev/zero | tr '\0' x)")"
expect "a hanging command" true "$(run one 2 'sleep 60' | sed 's/ 200$//' | jq .timed_out)"
SECONDS=0
expect "a program left behind" started "$(out 'sleep 300 >/dev/null & echo started')"
[ "$SECONDS" -lt 10 ] || { echo "it holds the answer" >&2; exit 1; }
expect "it goes on" yes "$(out "$running | grep -q 'sleep[ ]300' && echo yes")"
expect "endless output" 'true 200000' \
  "$(run one 20 yes | sed 's/ 200$//' | jq -r '"\(.cut) \(.output | length)"')"

expect "an ordinary user" 1000 "$(out 'id -u')"
expect "no capabilities" 0000000000000000 "$(out "awk '/CapEff/ {print \$2}' /proc/self/status")"
expect "own files" yes "$(out 'echo kept > ~/file && echo scratch > /tmp/file && echo yes')"
refused "the system is read-only" 'touch /usr/x || touch /etc/x'
expect "no network but its own" lo "$(out "awk -F: 'NR > 2 {print \$1}' /proc/net/dev | tr -d ' '")"
address="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$host")"
refused "no way to the host" "exec 3<>/dev/tcp/$address/22"
refused "no way to the internet" 'exec 3<>/dev/tcp/1.1.1.1/443'
refused "no home of the account" 'ls /home/kumonren || ls /var/lib/kumonren-sandboxes'
refused "no way through the first process" "ls /proc/1/root$root"
refused "no namespaces of its own" 'unshare -U true'

expect "another sandbox" ' 204' "$(api PUT two)"
expect "files of another agent" '' \
  "$(run two 10 'cat ~/file 2>/dev/null' | sed 's/ 200$//' | jq -r .output)"
expect "nor its programs" '' \
  "$(run two 10 "$running | grep -o 'sleep[ ]300' | head -1" | sed 's/ 200$//' | jq -r .output)"

# How a command ends when a person stops its turn.
answer="$work/answer"
SECONDS=0
run one 60 '(sleep 20; touch ~/left-went-on) >/dev/null & touch ~/began; sleep 20; touch ~/went-on' >"$answer" &
command=$!
for _ in {1..20}; do [ "$(out 'cat ~/began && echo yes')" = yes ] && break; sleep 0.5; done
expect "stop during a command" ' 204' "$(api POST one/stop)"
wait "$command"
[ "$SECONDS" -lt 18 ] || { echo "a stop waits for the command: $SECONDS s" >&2; exit 1; }
expect "a stopped command has no result" '{"error":"outcome_unknown"} 503' "$(cat "$answer")"
expect "stopped" '{"state":"stopped"} 200' "$(api GET one)"
expect "start after a stop" ' 204' "$(api PUT one)"
expect "files survive a stop" kept "$(out 'cat ~/file')"
expect "/tmp does not" '' "$(out 'cat /tmp/file 2>/dev/null')"
sleep "$((SECONDS > 22 ? 0 : 23 - SECONDS))"
expect "a stopped command does not go on, nor what it left behind" began \
  "$(out 'cd && ls began went-on left-went-on 2>/dev/null')"

# A stop waits for whoever holds the lock, as a start of the sandbox does.
docker exec -d -u kumonren "$host" flock "$root/.one.lock" sleep 4
sleep 1
SECONDS=0
expect "stop waits for the lock" ' 204' "$(api POST one/stop)"
[ "$SECONDS" -ge 2 ] || { echo "the stop did not wait" >&2; exit 1; }
expect "a start after it" ' 204' "$(api PUT one)"

for _ in 1 2 3; do
  api POST one/stop >/dev/null &
  stopping=$!
  api PUT one >/dev/null
  wait "$stopping"
done
expect "start after stops at the same time" ' 204' "$(api PUT one)"
expect "one holder" 1 "$(docker exec "$host" sh -c "cat /proc/[0-9]*/cmdline 2>/dev/null | tr '\0' '\n' | grep -c '^$root/one\$'" | awk '{print ($1 >= 1 && $1 <= 2)}')"

docker exec "$host" sh -c "kill -KILL \"\$(cat $root/one/pid)\""
expect "a holder that died" '{"state":"stopped"} 200' "$(api GET one)"
expect "start after a crash" ' 204' "$(api PUT one)"
expect "files survive a crash" kept "$(out 'cat ~/file')"

serve
expect "it runs on after a restart of the launcher" '{"state":"running"} 200' "$(api GET one)"

expect "a directory without rights" yes "$(out 'mkdir -p ~/d/e && chmod 000 ~/d && echo yes')"
expect "remove" ' 204' "$(api DELETE one)"
expect "nothing is left" '{"state":"absent"} 200' "$(api GET one)"
expect "start from nothing" ' 204' "$(api PUT one)"
expect "removed files are gone" '' "$(out 'cat ~/file 2>/dev/null')"

# A host that shows another key gets no command.
host_key="SHA256:$(head -c 32 /dev/urandom | base64 | tr -d '=')"
docker rm -f "$launcher" >/dev/null
docker run -d --name "$launcher" --network "$net" -p 127.0.0.1:4199:4100 \
  -v "$work/keys:/ssh:ro" -e LAUNCHER_TOKEN="$token" \
  -e KUMONREN_HUB_URL=http://hub:4000 -e SANDBOX_DRIVER=ssh \
  -e SANDBOX_SSH_HOST="$host" -e SANDBOX_SSH_USER=kumonren \
  -e SANDBOX_SSH_KEYS=/ssh -e SANDBOX_SSH_HOST_KEY="$host_key" \
  "$launcher" >/dev/null
sleep 3
expect "another host key" 503 "$(curl -s -m 30 -o /dev/null -w '%{http_code}' \
  http://127.0.0.1:4199/readyz)"
echo "ssh smoke: ok"
