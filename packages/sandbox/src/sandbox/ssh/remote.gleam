//// The shell scripts that the SSH driver runs on the other host. A sandbox is
//// a directory there, and while it runs one process holds its namespaces: the
//// process ids and a network of its own with no way out. Every command enters
//// them and sees, through `bwrap`, the system read-only and the files of its
//// own sandbox only. When the holder is killed, the kernel kills all inside.

import gleam/list
import gleam/string
import sandbox/domain.{type Name}

/// Sets `d` to the directory of the sandbox and tells whether its holder lives.
/// `lock` keeps a start, a stop and a removal of one sandbox apart, and
/// `inside` runs a program in the namespaces of the holder: in a user namespace
/// of its own without any capability, so it cannot undo the mounts or enter
/// another process.
const head =
  "set -u
root=$1 name=$2
shift 2
d=$root/$name
pid=
alive() {
  pid=$(cat \"$d/pid\" 2>/dev/null) && [ -n \"$pid\" ] &&
    tr '\\0' ' ' 2>/dev/null <\"/proc/$pid/cmdline\" |
      grep -qF -- \"kumonren-holder $d \"
}
lock() {
  exec 9>\"$root/.$name.lock\" && flock 9
}
first_of() {
  children=$(cat \"/proc/$1/task/$1/children\" 2>/dev/null)
  echo \"${children%% *}\"
}
inside() {
  child=$(first_of \"$pid\")
  [ -n \"$child\" ] || exit 3
  umask 022
  exec nsenter --target \"$child\" --user --mount --pid --net --ipc --uts \\
    --preserve-credentials \\
    bwrap --unshare-user --disable-userns --uid 1000 --gid 1000 \\
    --cap-drop ALL --die-with-parent \\
    --ro-bind /usr /usr --ro-bind /etc /etc \\
    --symlink usr/bin /bin --symlink usr/sbin /sbin \\
    --symlink usr/lib /lib --symlink usr/lib64 /lib64 \\
    --bind /proc /proc --dev /dev \\
    --bind \"$d/tmp\" /tmp --bind \"$d/files\" /sandbox --chdir /sandbox \\
    --clearenv --setenv HOME /sandbox --setenv LANG C.UTF-8 \\
    --setenv PATH /usr/local/bin:/usr/bin:/bin \\
    -- \"$@\"
}
"

const state =
  "[ -d \"$d\" ] || { echo absent; exit 0; }
if ! alive; then echo stopped
elif [ -e \"$d/ready\" ]; then echo running
else echo changing
fi"

/// One holder, however many starts meet. It waits for the orphans that its
/// commands leave behind. A host that cannot run a command in it is told now,
/// not at each command.
const start =
  "umask 077
lock || exit 1
mkdir -p \"$d/files\" || exit 1
alive && [ -e \"$d/ready\" ] && exit 0
alive && kill -KILL \"$pid\"
rm -f \"$d/ready\" \"$d/pid\"
# What is in /tmp lasts as long as the sandbox runs.
[ -d \"$d/tmp\" ] && chmod -R u+rwX \"$d/tmp\" && rm -rf -- \"$d/tmp\"
mkdir \"$d/tmp\" || exit 1
setsid unshare --user --map-root-user --mount --pid --net --ipc --uts \\
  --fork --kill-child --mount-proc \\
  sh -c 'touch \"$1/ready\"; while :; do sleep 3600 & wait $!; done' \\
  kumonren-holder \"$d\" </dev/null >/dev/null 2>&1 9>&- &
pid=$!
echo \"$pid\" >\"$d/pid\"
for _ in $(seq 100); do
  [ -e \"$d/ready\" ] && break
  sleep 0.05
done
[ -e \"$d/ready\" ] &&
  (inside test -x /usr/local/bin/run-command.sh) </dev/null 9>&- && exit 0
kill -KILL \"$pid\" 2>/dev/null
rm -f \"$d/ready\" \"$d/pid\"
echo 'no command can run in a sandbox on this host' >&2
exit 1"

/// The holder and the first process inside are both waited for: the kernel
/// keeps that one until every other process of the sandbox is gone.
const halt =
  "lock || exit 1
gone() {
  ! [ -e \"/proc/$1\" ] || grep -qs '^State:[[:space:]]*Z' \"/proc/$1/status\"
}
if alive; then
  child=$(first_of \"$pid\")
  kill -KILL \"$pid\"
  for _ in $(seq 200); do
    gone \"$pid\" && { [ -z \"$child\" ] || gone \"$child\"; } && break
    sleep 0.05
  done
  if ! gone \"$pid\" || { [ -n \"$child\" ] && ! gone \"$child\"; }; then
    echo 'the processes of the sandbox did not end' >&2
    exit 1
  fi
fi
rm -f \"$d/ready\" \"$d/pid\""

/// A command may take the rights of a directory away from its owner.
const remove =
  "
if [ -d \"$d\" ]; then
  chmod -R u+rwX \"$d\"
  rm -rf -- \"$d\"
fi"

/// Exit 3 says that the command did not run.
const enter =
  "alive && [ -e \"$d/ready\" ] || exit 3
inside \"$@\""

const awake =
  "set -u
root=$1
for d in \"$root\"/*; do
  pid=$(cat \"$d/pid\" 2>/dev/null) && [ -n \"$pid\" ] &&
    tr '\\0' ' ' 2>/dev/null <\"/proc/$pid/cmdline\" |
    grep -qF -- \"kumonren-holder $d \" && echo \"${d##*/}\"
done
exit 0"

/// What the driver asks the other host to do with one sandbox.
pub type Step {
  State
  Start
  Stop
  Remove
  /// Followed by the arguments of the command.
  Enter(arguments: List(String))
}

/// The command line that does `step` for this sandbox below `root`.
pub fn line(step: Step, root root: String, name name: Name) -> String {
  let #(body, rest) = case step {
    State -> #(state, [])
    Start -> #(start, [])
    Stop -> #(halt, [])
    Remove -> #(halt <> remove, [])
    Enter(arguments:) -> #(enter, arguments)
  }
  shell(head <> body, [root, domain.value(name), ..rest])
}

/// The command line that lists the sandboxes that run below `root`.
pub fn list_awake(root root: String) -> String {
  shell(awake, [root])
}

/// `sh -c` with each word quoted, because the other host reads one line.
pub fn shell(script: String, arguments: List(String)) -> String {
  ["sh", "-c", script, "kumonren", ..arguments]
  |> list.map(quote)
  |> string.join(" ")
}

fn quote(word: String) -> String {
  "'" <> string.replace(word, "'", "'\\''") <> "'"
}
