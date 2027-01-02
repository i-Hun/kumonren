# shellcheck shell=bash
# Checks real sandboxes through the launcher: what a command may do, what it
# may not, and that files survive a stop and a crash. The same for every driver.
# deploy/compose/sandbox-smoke.sh and deploy/kind/smoke.sh source it, after they
# set LAUNCHER_URL, LAUNCHER_TOKEN, FORBIDDEN, addresses that no sandbox may
# reach, WRITABLE, the only places it may write, and INSIDE, a name that leads to
# a private address, with INSIDE_DENIED, what the log says about it then. They
# define these functions:
#   crash NAME   kills the main process of the sandbox from the outside
#   holders NAME prints every sandbox that has the disk of this one
#   allow HOSTS  sets the hosts that sandboxes may reach, with commas between them
#   denials      prints the log with the refused connections
#   extra        checks of this driver, while the sandbox $one runs with ~/file
#   leave        cleans up after the caller at the end
: "${LAUNCHER_URL:?}" "${LAUNCHER_TOKEN:?}" "${FORBIDDEN:?}" "${WRITABLE:?}" "${INSIDE:?}" "${INSIDE_DENIED:?}"
# The first name is as long as that of the personal sandbox of somebody who
# signed in with a company: 32 characters.
one="smoke-$(date +%s)-of-a-company-id" two="smoke-$(date +%s)-b"
api() { # METHOD PATH [BODY]: prints the body and the status
  curl -sS -m 120 -w ' %{http_code}' -X "$1" "$LAUNCHER_URL/v1/sandboxes/$2" \
    -H "authorization: Bearer ${token:-$LAUNCHER_TOKEN}" -H "content-type: application/json" -d "${3:-}"
}
# An unknown outcome of a start is no failure: the launcher lets a caller ask
# again, and the engine does so up to three times.
start() { # NAME: prints the body and the status
  local reply attempt
  for attempt in 1 2 3; do
    reply="$(api PUT "$1")"
    [ "$reply" = '{"error":"outcome_unknown"} 503' ] || break
    echo "start $attempt of $1: $reply" >&2
    sleep 1
  done
  printf %s "$reply"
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
lost_start() { # NAME: the caller is gone before the launcher answers
  curl -sS -m 0.3 -o /dev/null -X PUT "$LAUNCHER_URL/v1/sandboxes/$1" \
    -H "authorization: Bearer $LAUNCHER_TOKEN" 2>/dev/null || true
}
closed() { # WHAT: no sandbox may reach these, whatever is on the list
  local address
  for address in $FORBIDDEN; do
    # Any answer straight from the address is a way out, an error or a foreign
    # certificate too. The proxy answers with an error itself, so through it only
    # a success counts.
    refused "$1 to $address" "curl -ksS -m 4 --noproxy '*' $address || curl -ksSf -m 4 $address"
  done
}
told() { # WHAT PATTERN: the log gets a refusal some seconds later
  local found=no
  for _ in {1..20}; do
    if grep -q -- "$2" <<<"$(denials)"; then found=yes && break; fi
    sleep 1
  done
  expect "$1" yes "$found"
}
revive() { # WHAT: right after a crash the old state may still be reported
  local started
  for _ in {1..20}; do
    started="$(api PUT "$one")"
    if [ "$started" = ' 204' ] && [ "$(out 'echo fine' 2>/dev/null)" = fine ]; then break; fi
    sleep 2
  done
  expect "$1" ' 204' "$started"
  expect "$1: it answers" fine "$(out 'echo fine')"
}
# Tries to write in every directory and to every file, and prints where it could.
# A refused write to /usr says nothing: an ordinary user may not write there
# anyway. The places that anyone may write are named, since a sandbox may be
# unable to list what is above them. /proc and /sys belong to the kernel.
everywhere='python3 - <<"END"
import os
seen, found = {"/proc", "/sys"}, set()
def writes(path, flags):
    try:
        os.close(os.open(path, os.O_WRONLY | os.O_NONBLOCK | flags, 0o600))
        return True
    except OSError:
        return False
def look(directory):
    if directory in seen or os.path.islink(directory):
        return
    seen.add(directory)
    probe = os.path.join(directory, ".write-probe")
    if writes(probe, os.O_CREAT | os.O_EXCL):
        os.unlink(probe)
        found.add(directory)
        return
    try:
        entries = list(os.scandir(directory))
    except OSError:
        return
    for entry in entries:
        if entry.is_dir(follow_symlinks=False):
            look(entry.path)
        elif entry.is_file(follow_symlinks=False) and writes(entry.path, 0):
            found.add(entry.path)
for start in ["/", "/bin", "/dev", "/etc", "/lib", "/usr", "/var", "/run",
              "/run/lock", "/var/tmp", "/dev/shm", "/dev/mqueue", "/sandbox", "/tmp"]:
    look(start)
if writes("/dev/termination-log", 0):
    found.add("/dev/termination-log")
print(*sorted(found))
END'
[ "${#one}" = 32 ] || { echo "the long name has ${#one} characters" >&2; exit 1; }
trap 'api DELETE "$one" >/dev/null || true; api DELETE "$two" >/dev/null || true; leave' EXIT

expect "a foreign token" '{"error":"unauthorized"} 401' "$(token=wrong api GET "$one")"
expect "nothing there yet" '{"state":"absent"} 200' "$(api GET "$one")"
expect "a command without a sandbox" '{"error":"not_running"} 409' "$(run "$one" 5 true)"
expect "start" ' 204' "$(start "$one")"
expect "start again" ' 204' "$(start "$one")"
expect "running" '{"state":"running"} 200' "$(api GET "$one")"

expect "output and exit code" '{"exit_code":3,"timed_out":false,"cut":false,"output":"привет\nerr\n"} 200' \
  "$(run "$one" 10 'echo привет; echo err >&2; exit 3')"
expect "a command of 90 KB" fine "$(out "echo fine #$(head -c 90000 /dev/zero | tr '\0' x)")"
expect "a hanging command" 'true' "$(run "$one" 2 'sleep 60' | sed 's/ 200$//' | jq .timed_out)"
SECONDS=0
expect "a program left behind" started "$(out 'sleep 25 & echo started')"
[ "$SECONDS" -lt 10 ] || { echo "a program left behind holds the answer" >&2; exit 1; }
expect "endless output" 'true 200000' "$(run "$one" 20 yes | sed 's/ 200$//' | jq -r '"\(.cut) \(.output | length)"')"

expect "an ordinary user" 10001 "$(out 'id -u')"
expect "no capabilities" 0000000000000000 "$(out "awk '/CapEff/ {print \$2}' /proc/self/status")"
expect "own files" yes "$(out 'echo kept > ~/file && cat ~/file >/dev/null && echo yes')"
expect "tools for the checks below" yes "$(out 'curl --version >/dev/null && python3 -c "b = bytearray(200 << 20)" && echo yes')"
expect "nothing else can be written" "$WRITABLE" "$(out "$everywhere")"
refused "no Docker socket" 'test -e /var/run/docker.sock || test -e /run/docker.sock'
refused "no secrets of ours" 'cat /proc/[0-9]*/environ | tr "\0" "\n" | grep -E "^[^=]*(TOKEN|PASSWORD|SECRET|DATABASE)"'
refused "no private keys" 'grep -rlsE -e "-BEGIN [A-Z ]*PRIVATE KEY" /etc /run /var /opt /home /root /sandbox /tmp'
closed "no way"
told "a refused host is in the log" 'example\.com'
refused "process limit" 'python3 -c "
import subprocess
running = [subprocess.Popen([\"sleep\", \"5\"]) for _ in range(1000)]"'
# Not inside: while the programs above run, there may be no place for a command.
sleep 6
expect "it still answers" fine "$(out 'echo fine')"
# In Kubernetes the kernel kills the whole sandbox with the command, so there may
# be no answer. The files must stay.
case "$(run "$one" 30 'python3 -c "b = bytearray(3 << 30)" >/dev/null 2>&1 && echo yes || echo no')" in
  *yes*) echo "memory limit: a command got 3 GiB" >&2; exit 1 ;;
  *) echo "ok: memory limit" ;;
esac
revive "start after the memory limit"
expect "files survive the memory limit" kept "$(out 'cat ~/file')"

lost_start "$two"
expect "another sandbox, after a start whose answer was lost" ' 204' "$(start "$two")"
expect "files of another agent" '' "$(run "$two" 10 'cat ~/file 2>/dev/null' | sed 's/ 200$//' | jq -r .output)"
expect "only its own agent has a disk" "$one $two" "$(holders "$one") $(holders "$two")"

expect "stop" ' 204' "$(api POST "$one/stop")"
expect "start after a stop" ' 204' "$(start "$one")"
expect "files survive a stop" kept "$(out 'cat ~/file')"
for _ in 1 2 3; do
  api POST "$one/stop" >/dev/null &
  stopping=$!
  api PUT "$one" >/dev/null
  wait "$stopping"
done
revive "start after stops at the same time"
expect "files survive stops and starts at the same time" kept "$(out 'cat ~/file')"

# How a command ends when a person stops its turn.
answer="$(mktemp)"
SECONDS=0
run "$one" 60 '(sleep 20; touch ~/left-went-on) & touch ~/began; sleep 20; touch ~/went-on' >"$answer" &
running=$!
for _ in {1..20}; do [ "$(out 'cat ~/began && echo yes')" = yes ] && break; sleep 0.5; done
expect "a command is running" yes "$(out 'cat ~/began && echo yes')"
expect "stop during a command" ' 204' "$(api POST "$one/stop")"
wait "$running"
[ "$SECONDS" -lt 18 ] || { echo "a stop waits for the command: $SECONDS s" >&2; exit 1; }
expect "a stopped command has no result" '{"error":"outcome_unknown"} 503' "$(cat "$answer")"
rm "$answer"
revive "start after a stopped command"
[ "$SECONDS" -gt 22 ] || sleep "$((23 - SECONDS))"
expect "a stopped command does not go on, nor what it left behind" began \
  "$(out 'cd && ls began went-on left-went-on 2>/dev/null')"

crash "$one"
revive "start after a crash"
expect "files survive a crash" kept "$(out 'cat ~/file')"
extra

# A host the list opens: what is tested is the proxy and the list, not the host.
outside=hex.pm
allow "$outside,files.pythonhosted.org,$INSIDE"
expect "start with hosts on the list" ' 204' "$(start "$one")"
expect "a host on the list" 200 "$(out "curl -sS -m 20 -o /dev/null -w '%{http_code}' https://$outside/")"
expect "a package of Python" yes "$(run "$one" 120 'cd /tmp && python3 -m venv v &&
  v/bin/pip download --quiet --no-deps --no-cache-dir \
    https://files.pythonhosted.org/packages/b7/ce/149a00dd41f10bc29e5921b496af8b574d8413afcd5e30dfa0ed46c2cc5e/six-1.17.0-py2.py3-none-any.whl &&
  ls six-*.whl >/dev/null && echo yes' |
  sed 's/ 200$//' | jq -r .output | grep . | tail -1)"
closed "still no way"
refused "a private address behind a name on the list" "curl -ksS -m 15 https://$INSIDE/"
told "its refusal is in the log" "$INSIDE_DENIED"
refused "a host on the list without HTTPS" "curl -sSf -m 15 http://$outside/"
allow "*"
expect "start with every public host" ' 204' "$(start "$one")"
expect "a host that nobody named" 200 "$(out "curl -sS -m 20 -o /dev/null -w '%{http_code}' https://$outside/")"
expect "the same without HTTPS gets an answer" yes \
  "$(out "curl -sS -m 20 -o /dev/null -w '%{http_code}' http://$outside/ | grep -q '^[23]' && echo yes")"
refused "a private address behind a public name" "curl -ksS -m 15 https://$INSIDE/"
expect "a server of its own" yes "$(out 'cd /tmp && python3 -m http.server 8000 >/dev/null 2>&1 &
  sleep 1; curl -sSf -m 4 -o /dev/null http://localhost:8000/ && echo yes; kill $!')"
allow ""
expect "start without hosts" ' 204' "$(start "$one")"
refused "a host that was taken off the list" "curl -ksS -m 15 https://$outside/"

expect "remove" ' 204' "$(api DELETE "$one")"
for _ in {1..10}; do [ "$(api GET "$one")" = '{"state":"absent"} 200' ] && break; sleep 1; done
expect "start from nothing" ' 204' "$(start "$one")"
expect "removed files are gone" '' "$(out 'cat ~/file 2>/dev/null')"
echo "sandbox smoke: ok"
