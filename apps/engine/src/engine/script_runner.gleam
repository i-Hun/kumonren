//// The sandbox side of run_script. The worker has no hub connection.

pub const source =
  "import ctypes, os, signal, sys

# prctl(PR_SET_PDEATHSIG, SIGKILL). Register first, then check that
# this is still the supervisor that actually launched us.
if ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGKILL, 0, 0, 0) != 0:
    raise OSError(ctypes.get_errno(), 'cannot bind to the script supervisor')
if os.getppid() != int(sys.argv[2]):
    sys.exit(1)

# Keep the live lock for the life of Python, not across its forks or execs.
for fd in (8, 9):
    os.set_inheritable(fd, False)
def _close_mailbox_in_child():
    os.close(8)
    os.close(9)
os.register_at_fork(after_in_child=_close_mailbox_in_child)

import hashlib, json, tempfile, threading, time

_directory, _seconds = '/proc/self/fd/8', int(sys.argv[1])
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


if os.path.lexists(os.path.join(_directory, 'cancel')):
    sys.exit(0)
with open(os.path.join(_directory, 'script.py'), encoding='utf-8') as _file:
    _source = _file.read()
signal.signal(signal.SIGALRM, signal.SIG_DFL)
signal.setitimer(signal.ITIMER_REAL, _seconds)
exec(compile(_source, 'script.py', 'exec'),
     {'__name__': '__main__', 'call_tool': call_tool, 'ToolError': ToolError})
"

/// The session leader and Python share the live lock. Only the leader clears
/// processes in its own session; no PID comes from the mailbox. The pipe is
/// drained even after the output file reaches its cap.
pub fn supervisor(prefix: String) -> String {
  "root=$1
seconds=$2
cap=$3
[ ! -e cancel ] && [ ! -L cancel ] || exit 0
exec 8<. || exit 1
mkfifo stream || exit 1
{
  head -c \"$cap\" > output
  cat >/dev/null
} 8<&- 9>&- < stream &
reader=$!
(
  cd -- \"$root\" || exit 1
  " <> prefix <> "exec env PYTHONHASHSEED=0 python3 /proc/self/fd/8/run.py \"$seconds\" \"$$\"
) > stream 2>&1 &
worker=$!

# Use handles checked against this still-live session, not a numeric PID
# that could have been reused between inspection and the signal.
sweep() {
  python3 - \"$$\" 8<&- 9>&- <<'PY'
import os, signal, sys
session, myself = int(sys.argv[1]), os.getpid()
for name in os.listdir('/proc'):
    if not name.isascii() or not name.isdecimal():
        continue
    pid = int(name)
    if pid in (session, myself):
        continue
    try:
        if os.getsid(pid) != session:
            continue
        fd = os.pidfd_open(pid)
        try:
            if os.getsid(pid) == session:
                signal.pidfd_send_signal(fd, signal.SIGKILL)
        finally:
            os.close(fd)
    except ProcessLookupError:
        pass
PY
}

# The supervisor, not an orphanable watcher, reacts to cancellation.
while [[ $'\\n'$(jobs -pr)$'\\n' == *$'\\n'\"$worker\"$'\\n'* ]]; do
  if [ -e cancel ] || [ -L cancel ]; then
    sweep
    break
  fi
  sleep 0.1 8<&- 9>&-
done
wait \"$worker\"
code=$?
for ((i=0; i<20; i++)); do
  kill -0 \"$reader\" 2>/dev/null || break
  sleep 0.01 8<&- 9>&-
done
sweep
wait \"$reader\" 2>/dev/null
[ ! -e cancel ] && [ ! -L cancel ] || exit 0
printf '%s' \"$code\" > exit.tmp && mv -fT -- exit.tmp exit
"
}
