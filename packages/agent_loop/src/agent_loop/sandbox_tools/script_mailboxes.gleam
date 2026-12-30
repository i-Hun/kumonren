//// The exact mailbox of one outer run_script call. These commands are used
//// by both a live claim and the hub's terminal-turn maintenance.

import agent_loop/sandbox_tools/commands
import gleam/bit_array
import gleam/crypto
import gleam/string

pub type Protocol {
  Protocol(
    create: String,
    enter: String,
    library: String,
    poll: String,
    cleanup: String,
    command: fn(String, List(String)) -> String,
    clear_seconds: Int,
    missing: Int,
  )
}

pub const protocol =
  Protocol(
    create: create,
    enter: enter,
    library: library,
    poll: poll,
    cleanup: clear_script,
    command: commands.bash_with_arguments,
    clear_seconds: 5,
    missing: 80,
  )

pub const directory = ".kumonren/scripts"

pub fn path(turn_id: String, call_id: String) -> String {
  let id = crypto.hash(crypto.Sha256, <<turn_id:utf8, "/":utf8, call_id:utf8>>)
  directory <> "/" <> string.slice(bit_array.base16_encode(id), 0, 32)
}

/// Pin the home and descend one component at a time, never following links.
const home =
  "root=$(pwd -P) && cd -P -- \"$root\" || exit 83
leaf=${1##*/}
[[ $leaf =~ ^[a-fA-F0-9]{32}$ ]] || exit 83
enter_directory() {
  [ ! -L \"$1\" ] || exit 83
  [ -e \"$1\" ] || exit 80
  [ -d \"$1\" ] && [ -x \"$1\" ] || exit 83
  local expected=\"$PWD/$1\"
  cd -P -- \"$1\" && [ \"$PWD\" = \"$expected\" ] || exit 83
}
"

const enter = home <> "enter_directory .kumonren
enter_directory scripts
enter_directory \"$leaf\"
"

const files =
  "regular() { [ -f \"$1\" ] && [ ! -L \"$1\" ]; }
atomic() {
  local side
  side=$(mktemp .publish.XXXXXXXX) || return 1
  if printf %s \"$2\" > \"$side\" && mv -fT -- \"$side\" \"$1\"; then return 0; fi
  rm -f -- \"$side\"
  return 1
}
"

const create = home <> "make_directory() {
  [ -e \"$1\" ] || mkdir -- \"$1\" || exit 83
  enter_directory \"$1\"
}
make_directory .kumonren
make_directory scripts
mkdir -- \"$leaf\""

const library = enter <> files <> "boot() {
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
current() {
  regular cursor || return 1
  IFS= read -rn 180 cursor < cursor || :
  [ \"$1\" = \"$cursor\" ]
}
"

const poll = library <> "valid || exit 80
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

/// Wait for the worker and supervisor to close their live lock. Recheck the
/// directory's open lock inode before deleting. Never remove a sibling.
pub const clear_script = enter <> files <> "atomic cancel yes || exit 83
[ ! -L live ] && { [ ! -e live ] || regular live; } || exit 83
exec 9>>live && flock -w 3 9 || exit 83
cd -P -- .. && [ \"$PWD\" = \"$root/.kumonren/scripts\" ] || exit 83
[[ ! -L $leaf && ! -L $leaf/live && $leaf/live -ef /proc/self/fd/9 ]] || exit 83
rm -rf -- \"$leaf\" || exit 83
[ ! -e \"$leaf\" ] && [ ! -L \"$leaf\" ] || exit 83"

/// A fixed maintenance command: the only argument is the computed path made
/// of hex, which cannot change the command or name any other directory.
pub fn clear(path: String) -> String {
  commands.bash_with_arguments(clear_script, [path])
}
