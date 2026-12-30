//// The sandbox side of run_script. The worker has no hub connection.

pub const source =
  "import hashlib, json, os, signal, sys, tempfile, threading, time

_directory, _seconds = os.path.abspath(sys.argv[1]), int(sys.argv[2])
_next = 0


class ToolError(Exception):
    pass


class Answer(str):
    left_out = False


def call_tool(tool, arguments=None):
    global _next
    if threading.current_thread() is not threading.main_thread():
        raise RuntimeError('call_tool works only in the main thread')
    request = json.dumps(
        {'tool': tool, 'arguments': {} if arguments is None else arguments},
        ensure_ascii=False, allow_nan=False).encode()
    _next += 1
    name = os.path.join(_directory, str(_next))
    answer = name + '.' + hashlib.sha256(request).hexdigest() + '.reply'
    with tempfile.NamedTemporaryFile(dir=_directory, delete=False) as file:
        file.write(request)
    signal.setitimer(signal.ITIMER_REAL, 0)
    os.replace(file.name, name + '.request')
    while True:
        try:
            with open(answer, encoding='utf-8') as file:
                reply = json.load(file)
            break
        except FileNotFoundError:
            time.sleep(0.01)
    signal.setitimer(signal.ITIMER_REAL, _seconds)
    if 'answer' not in reply:
        raise ToolError(reply['error'])
    answer = Answer(reply['answer'])
    answer.left_out = bool(reply.get('left_out'))
    return answer


with open(os.path.join(_directory, 'script.py'), encoding='utf-8') as _file:
    _source = _file.read()
signal.signal(signal.SIGALRM, signal.SIG_DFL)
signal.setitimer(signal.ITIMER_REAL, _seconds)
exec(compile(_source, 'script.py', 'exec'),
     {'__name__': '__main__', 'call_tool': call_tool, 'ToolError': ToolError})
"

/// Pin the real home and descend one component at a time. A missing mailbox
/// is different from a path that points outside the expected directory.
pub const mailbox_home =
  "root=$(pwd -P) && cd -P -- \"$root\" || exit 83
leaf=${1##*/}
enter_directory() {
  [ ! -L \"$1\" ] || exit 83
  [ -e \"$1\" ] || exit 80
  [ -d \"$1\" ] || exit 83
  local expected=\"$PWD/$1\"
  cd -P -- \"$1\" && [ \"$PWD\" = \"$expected\" ] || exit 83
}
"

pub const mailbox_enter = mailbox_home <> "enter_directory .kumonren
enter_directory scripts
enter_directory \"$leaf\"
"

pub const mailbox_shell =
  mailbox_enter <> "regular() { [ -f \"$1\" ] && [ ! -L \"$1\" ]; }
boot() {
  read -r kernel < /proc/sys/kernel/random/boot_id &&
    IFS= read -r line < /proc/1/stat || return 1
  read -ra fields <<<\"${line##*') '}\"
  printf 'script-1 %s %s' \"$kernel\" \"${fields[19]}\"
}
valid() {
  regular boot || return 1
  IFS= read -rn 128 identity < boot || :
  [ \"$identity\" = \"$(boot)\" ]
}
live() {
  regular live || return 1
  flock -n -E 75 live true
  [ \"$?\" = 75 ]
}
terminal() { regular exit && regular output; }
evidence() { valid && { live || terminal; }; }
atomic() {
  local side
  side=$(mktemp .publish.XXXXXXXX) || return 1
  if printf %s \"$2\" > \"$side\" && mv -fT -- \"$side\" \"$1\"; then return 0; fi
  rm -f -- \"$side\"
  return 1
}
current() {
  regular cursor || return 1
  IFS= read -rn 180 cursor < cursor || :
  [ \"$1\" = \"$cursor\" ]
}
"

pub const mailbox_poll = mailbox_shell <> "valid || exit 80
SECONDS=0
while ((SECONDS < 1)); do
  if terminal; then
    printf 'exit\\n'; head -c 4 -- exit; printf '\\n'; head -c \"$5\" -- output
    exit
  fi
  # The exit may have been published as the lock was released.
  if ! live; then terminal && continue; exit 80; fi
  if regular \"$2\"; then
    size=$(stat -c %s -- \"$2\") || exit 83
    [ \"$size\" -le \"$3\" ] || exit 82
    if [ \"$size\" -le \"$4\" ]; then
      printf 'request\\n'; head -c \"$4\" -- \"$2\"
    else
      printf large
    fi
    exit
  fi
  sleep 0.02
done
printf pending"

/// The session leader inherits the live lock. Only it can use child PIDs that
/// it got from the shell; neither the engine nor a later shell reads a PID
/// from the mailbox. Like a sandbox job, this session outlives its launch
/// command. The pipe is drained even after the output file reaches its cap.
pub const supervisor =
  "dir=$PWD
root=$1
seconds=$2
cap=$3
mkfifo stream || exit 1
{
  head -c \"$cap\" > output
  cat >/dev/null
} 9>&- < stream &
reader=$!
(
  cd -- \"$root\" || exit 1
  exec env PYTHONHASHSEED=0 python3 \"$dir/run.py\" \"$dir\" \"$seconds\"
) 9>&- > stream 2>&1 &
worker=$!
trap 'kill -KILL \"$worker\" 2>/dev/null' USR1
(
  while [ ! -f cancel ]; do sleep 0.1; done
  kill -USR1 \"$$\"
) 9>&- &
watcher=$!
wait \"$worker\"
code=$?
kill \"$watcher\" 2>/dev/null
if [ -f cancel ]; then wait \"$worker\" 2>/dev/null; fi
for ((i=0; i<20; i++)); do
  kill -0 \"$reader\" 2>/dev/null || break
  sleep 0.01
done
# Reap anything left in our own, still-live session (for example a child
# that kept stdout open). No session or member ID comes from a file we wrote.
for file in $(LC_ALL=C grep -lsE \"\\) [A-Za-z] -?[0-9]+ -?[0-9]+ $$ \" /proc/[0-9]*/stat 2>/dev/null); do
  line=
  IFS= read -r -d '' line 2>/dev/null <\"$file\"
  read -r state parent group session rest <<<\"${line##*') '}\"
  pid=${file%/stat}; pid=${pid#/proc/}
  [ \"$session\" = \"$$\" ] && [ \"$pid\" != \"$$\" ] && [ \"$state\" != Z ] || continue
  kill -KILL \"$pid\" 2>/dev/null
done
wait \"$reader\" 2>/dev/null
[ ! -f cancel ] || exit 0
printf '%s' \"$code\" > exit.tmp && mv -fT -- exit.tmp exit
"
