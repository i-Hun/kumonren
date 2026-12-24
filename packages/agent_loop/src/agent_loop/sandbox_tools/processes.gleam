//// The bash text of background processes. A process is a session of its own in
//// the sandbox with a directory under `.kumoren/jobs`, so it outlives the
//// command that started it, on every driver, until the sandbox stops.

import gleam/string

/// Most processes that may run at once.
pub const running_limit = 8

/// Output is kept in two files of this size: the latest one to two of them.
pub const segment_bytes = 500_000

/// Most new output that one reading shows.
pub const reading_bytes = 40_000

/// Exit codes of the scripts below.
pub const too_many = 90

pub const no_process = 91

/// What `probe` prints when a process runs.
pub const alive = "kumoren: a process runs"

/// A restart of the sandbox gives its first process a new start time.
const library =
  "root=.kumoren/jobs
boot() { printf '%s %s' \"$(cat /proc/sys/kernel/random/boot_id)\" \"$(sed 's/.*) //' /proc/1/stat | cut -d ' ' -f 20)\"; }
running() {
  [ \"$(cat \"$1/boot\" 2>/dev/null)\" = \"$(boot)\" ] &&
    kill -0 -- \"-$(cat \"$1/pid\" 2>/dev/null)\" 2>/dev/null
}
status() {
  if running \"$1\"; then echo running
  elif [ -f \"$1/stopped\" ]; then echo stopped
  elif [ -f \"$1/exit\" ]; then echo \"ended with exit code $(cat \"$1/exit\")\"
  elif [ \"$(cat \"$1/boot\")\" != \"$(boot)\" ]; then echo 'lost: the sandbox restarted'
  else echo killed
  fi
}
jobs_in_order() { ls \"$root\" 2>/dev/null | sort -n; }
"

/// Tells once which processes ended because the sandbox restarted. It goes in
/// front of a command of the model, in a subshell of its own.
const notice = library <> "for id in $(jobs_in_order); do
  job=\"$root/$id\"
  [ -f \"$job/exit\" ] || [ -f \"$job/stopped\" ] || [ -f \"$job/told\" ] && continue
  [ \"$(cat \"$job/boot\")\" = \"$(boot)\" ] && continue
  printf '[the sandbox restarted: process %s was lost: %s]\\n' \"$id\" \"$(head -c 200 \"$job/command\")\"
  : > \"$job/told\"
done
"

/// Runs the command and keeps the latest of its output. It goes on reading
/// whatever the command prints, so the limit never stops the process.
const supervisor =
  "dir=\"$1\" segment=\"$2\" base=0
echo $$ > \"$dir/pid\"
bash -c \"$(cat \"$dir/command\")\" </dev/null 2>&1 | {
  while :; do
    stdbuf -o0 head -c \"$segment\" >> \"$dir/out\"
    [ \"$(stat -c %s \"$dir/out\")\" -ge \"$segment\" ] || break
    mv \"$dir/out\" \"$dir/prev\"
    : > \"$dir/out\"
    base=$((base + segment))
    echo \"$base\" > \"$dir/base\"
  done
}
echo \"${PIPESTATUS[0]}\" > \"$dir/exit\""

/// Arguments: the command, the running limit, the size of a segment and the
/// supervisor. Prints the number of the new process.
const begin =
  "mkdir -p \"$root\" || exit 1
count=0
for id in $(jobs_in_order); do
  running \"$root/$id\" && count=$((count + 1))
done
[ \"$count\" -lt \"$2\" ] || exit 90
for id in $(jobs_in_order | head -n -20); do
  running \"$root/$id\" || rm -rf -- \"$root/$id\"
done
last=\"$(jobs_in_order | tail -n 1)\"
id=$((${last:-0} + 1))
dir=\"$root/$id\"
mkdir \"$dir\" || exit 1
printf %s \"$1\" > \"$dir/command\" && boot > \"$dir/boot\" && : > \"$dir/out\" || exit 1
setsid bash -c \"$4\" job \"$dir\" \"$3\" </dev/null >/dev/null 2>&1 &
for _ in {1..200}; do
  [ -s \"$dir/pid\" ] && break
  sleep 0.01
done
[ -s \"$dir/pid\" ] || exit 1
echo \"$id\""

/// Shows what `$dir` printed since the last reading and its state. `$2` is the
/// most bytes to show.
const show =
  "seen=\"$(cat \"$dir/seen\" 2>/dev/null || echo 0)\"
state=\"$(status \"$dir\")\"
base=\"$(cat \"$dir/base\" 2>/dev/null || echo 0)\"
total=$((base + $(stat -c %s \"$dir/out\")))
oldest=\"$base\"
[ -f \"$dir/prev\" ] && oldest=$((base - $(stat -c %s \"$dir/prev\")))
from=\"$seen\"
[ \"$from\" -ge \"$oldest\" ] || from=\"$oldest\"
[ $((total - from)) -le \"$2\" ] || from=$((total - $2))
[ \"$from\" -le \"$seen\" ] || echo \"[$((from - seen)) bytes of earlier output are not shown; the latest are in $dir/prev and $dir/out]\"
if [ \"$from\" -lt \"$base\" ]; then
  tail -c \"$((base - from))\" \"$dir/prev\"
  head -c \"$((total - base))\" \"$dir/out\"
else
  tail -c \"+$((from - base + 1))\" \"$dir/out\" | head -c \"$((total - from))\"
fi
echo \"$total\" > \"$dir/seen\"
[ \"$total\" -gt \"$seen\" ] || echo '[no new output]'
printf '\\n[process %s: %s]\\n' \"$1\" \"$state\""

const find =
  "dir=\"$root/$1\"
[ -d \"$dir\" ] || exit 91
"

/// Arguments: the number, the bytes to show and the seconds to wait.
const await =
  "SECONDS=0
while running \"$dir\" && [ \"$SECONDS\" -lt \"$3\" ]; do sleep 0.2; done
"

const end =
  "if running \"$dir\"; then
  group=\"-$(cat \"$dir/pid\")\"
  : > \"$dir/stopped\"
  kill -TERM -- \"$group\" 2>/dev/null
  for _ in {1..30}; do
    running \"$dir\" || break
    sleep 0.1
  done
  kill -KILL -- \"$group\" 2>/dev/null
fi
"

const table =
  "for id in $(jobs_in_order); do
  job=\"$root/$id\"
  printf '%s | %s | %s\\n' \"$id\" \"$(status \"$job\")\" \"$(head -c 200 \"$job/command\" | tr '\\n' ' ')\"
done"

pub type Script {
  Begin
  List
  Read
  Wait
  Stop
}

/// The script and, for `Begin`, what it takes after the command and the limits.
pub fn script(script: Script) -> String {
  case script {
    Begin -> library <> begin
    List -> library <> table
    Read -> library <> find <> show
    Wait -> library <> find <> await <> show
    Stop -> library <> find <> end <> show
  }
}

pub fn supervisor_script() -> String {
  supervisor
}

/// One line in front of a command of the model, so the command keeps its own
/// text. It costs nothing before the first background process.
pub fn restart_notice() -> String {
  let quoted =
    notice
    |> string.replace("\\", "\\\\")
    |> string.replace("'", "\\'")
    |> string.replace("\n", "\\n")
  notice_guard <> "(eval $'" <> quoted <> "')\n"
}

/// How the line of `restart_notice` begins.
pub const notice_guard = "[ ! -d .kumoren/jobs ] || "

/// Prints `alive` when a process runs.
pub fn probe() -> String {
  library <> "for id in $(jobs_in_order); do
  running \"$root/$id\" && { echo '" <> alive <> "'; break; }
done
true"
}
