//// The shell functions that every command of the checkpoints starts with.

import agent_loop/sandbox_tools/script_mailboxes as mailboxes

pub const directory = ".kumonren-checkpoints"

pub const script_mailboxes = mailboxes.directory

pub const worktrees = ".kumonren/worktrees"

pub const worktree_selections = ".kumonren-worktree-selections"

/// `sync` indexes files; `save` commits them and records permissions and paths
/// left out (unreadable, too large, or vanished). Excluded directories end in a
/// slash. `compare` indexes current files the checkpoint can speak of.
/// Ignore rules and filters are not applied; repositories below are read as
/// files. Each run resets Git settings and removes stale locks under its lock.
pub const prelude = "set -e
export LC_ALL=C
command -v git >/dev/null || exit 3
store=\"$PWD/" <> directory <> "\"
mkdir -p \"$store\"
printf '*\\n' > \"$store/.gitignore\"
if command -v flock >/dev/null; then
  exec 9>\"$store/lock\"; flock -w 30 9
  [ ! -d \"$store/git\" ] || find \"$store/git\" -type f -name '*.lock' -delete
fi
export GIT_DIR=\"$store/git\" GIT_WORK_TREE=\"$PWD\" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=kumonren GIT_AUTHOR_EMAIL=checkpoint@localhost GIT_COMMITTER_NAME=kumonren GIT_COMMITTER_EMAIL=checkpoint@localhost
[ -d \"$GIT_DIR\" ] || git init -q
rm -rf \"$GIT_DIR/config\" \"$GIT_DIR/commondir\" \"$GIT_DIR/info/attributes\"
printf '[core]\\nrepositoryformatversion = 0\\nbare = false\\nautocrlf = false\\nhooksPath = /dev/null\\nfsmonitor = false\\nbigFileThreshold = 8m\\ncommitGraph = false\\n[gc]\\nwriteCommitGraph = false\\n' > \"$GIT_DIR/config\"
mkdir -p \"$GIT_DIR/info\"
printf '* -text -eol -filter -ident -working-tree-encoding\\n' > \"$GIT_DIR/info/attributes\"
# What vanishes meanwhile makes find fail, but it has listed all the rest.
walk() {
  find . \\( -name .git -o -name node_modules -o -name .venv -o -name venv -o -name __pycache__ -o -name target -o -name .cache -o -path ./" <> directory <> " -o -path ./" <> script_mailboxes <> " -o -path ./" <> worktrees <> " -o -path ./" <> worktree_selections <> " -o -path ./.npm -o -path ./.cargo -o -path ./.rustup -o -path ./.local \\) -prune -o \\( \"$@\" \\) || true
}
has_admin_children() {
  for leaf in " <> script_mailboxes <> " " <> worktrees <> "; do
    [ ! -e \"$1/${leaf#*/}\" ] && [ ! -L \"$1/${leaf#*/}\" ] || return 0
  done
  return 1
}
keep_admin_parent() {
  [ -d ./.kumonren ] && [ ! -L ./.kumonren ] &&
    { [ ! -x ./.kumonren ] || has_admin_children ./.kumonren; }
}
closed() { walk -type d \\( ! -readable -o ! -executable \\) -prune \"$@\"; }
files() { closed -o \\( -type f -size -8192k -readable -o -type l \\) \"$@\"; }
left_out() { closed -printf '%P/\\0' -o -type f \\( ! -size -8192k -o ! -readable \\) -printf '%P\\0'; }
modes() { closed -o \\( -type f -size -8192k -readable -o -type d \\) \"$@\" -printf '%m %P\\0'; }
fits() { files -printf '%s\\n' | awk '{ n += 1; b += $1 } END { exit (n > 20000 || b > 536870912) }'; }
hold() {
  git ls-files -z | sort -z | comm -z -23 - \"$store/now\" | git update-index -z --force-remove --stdin &&
    git update-index -z --add --replace --remove --stdin < \"$store/now\"
}
# Other programs may change the files meanwhile: look again.
sync() {
  fits || exit 4
  for try in 1 2 3; do
    files -printf '%P\\0' | sort -z > \"$store/now\"
    if hold; then return; fi
  done
  exit 1
}
save() {
  sync
  { left_out; git ls-files -z | sort -z | comm -z -13 - \"$store/now\"; } > \"$store/left\"
  git update-ref \"refs/left/$1\" \"$(git hash-object -w --stdin < \"$store/left\")\"
  modes > \"$store/modes\"
  git update-ref \"refs/modes/$1\" \"$(git hash-object -w --stdin < \"$store/modes\")\"
  commit=$(git commit-tree \"$(git write-tree)\" -m checkpoint)
  git update-ref \"refs/checkpoints/$1\" \"$commit\"
}
compare() {
  if fits; then sync; else
    git read-tree \"refs/checkpoints/$1\"
    git ls-files -z | sort -z > \"$store/tracked\"
    files -printf '%P\\0' | sort -z | comm -z -12 \"$store/tracked\" - > \"$store/now\"
    hold
  fi
  git cat-file blob \"refs/left/$1\" > \"$store/left\"
  git update-index -z --force-remove --stdin < \"$store/left\"
  # All that is below a directory that could not be read then.
  sed -nz 's|/$||p' \"$store/left\" | GIT_LITERAL_PATHSPECS=1 xargs -0 -r git ls-files -z -- | git update-index -z --force-remove --stdin
  mark=$(echo 'a file of 8 MiB or more, or one that cannot be read' | git hash-object -w --stdin)
  left_out | sort -z > \"$store/left\"
  git ls-tree -r -z --name-only \"refs/checkpoints/$1\" | sort -z | comm -z -12 - \"$store/left\" | xargs -0 -r printf \"100644 $mark\\t%s\\0\" | git update-index -z --add --replace --index-info
}
# Files added since the checkpoint that the undo holds, and the directories that
# they leave empty.
remove_added() {
  sort -z \"$store/added\" | comm -z -12 - \"$store/held\" > \"$store/now\"
  mv \"$store/now\" \"$store/added\"
  xargs -0 -r rm -f -- < \"$store/added\"
  xargs -0 -r dirname -z -- < \"$store/added\" | sort -zu | { grep -zvx '\\.' || true; } | xargs -0 -r rmdir -p --ignore-fail-on-non-empty -- 2>/dev/null || true
}
# Keeps what is about to be written over and is not held by the undo. A hard
# link keeps the content, because git removes a file before it writes it.
keep_replaced() {
  walk ! -type d -printf '%P\\0' | sort -z | comm -z -23 - \"$store/held\" > \"$store/present\"
  sort -z \"$store/back\" | comm -z -12 - \"$store/present\" > \"$store/aside\"
  [ ! -s \"$store/aside\" ] || { mkdir -p \"$REPLACED\"; xargs -0 -r cp -P -l --parents -t \"$REPLACED\" -- < \"$store/aside\"; }
}
# A closed admin parent may hold reserved state. Keep its entry mode on failure.
remember_closed_parent() {
  [ ! -L ./.kumonren ] && [ -d ./.kumonren ] &&
    ! { [ -r ./.kumonren ] && [ -x ./.kumonren ]; } || return 0
  script_parent=$(stat -c '%d:%i:%a' -- ./.kumonren)
  trap 'status=$?
    if ! close_script_parent && [ \"$status\" -eq 0 ]; then status=1; fi
    exit \"$status\"' EXIT
}
close_script_parent() (
  [ ! -L ./.kumonren ] && [ -x ./.kumonren ] || return 0
  current=$(stat -c '%d:%i' -- ./.kumonren) || return 1
  [ \"$current\" = \"${script_parent%:*}\" ] || return 0
  # Pin the directory for chmod so a rename after the check cannot redirect it.
  cd -P ./.kumonren || return 1
  current=$(stat -c '%d:%i:%a' -- .) || return 1
  [ \"${current%:*}\" = \"${script_parent%:*}\" ] && [ \"$current\" != \"$script_parent\" ] || return 0
  has_admin_children . || return 0
  chmod \"0000${script_parent##*:}\" -- .
)
# Opens to their owner the directories that the checkpoint could read and that
# are closed now, the outer ones first: their files are compared and written like
# all others, and give_modes sets the mode at the end. Never through a link.
open_up() {
  git cat-file blob \"refs/modes/$1\" 2>/dev/null | xargs -0 -r sh -c '
    for entry; do
      p=./${entry#* }
      case \"$p\" in ./" <> script_mailboxes <> "|./" <> script_mailboxes <> "/*|./" <> worktrees <> "|./" <> worktrees <> "/*|./" <> worktree_selections <> "|./" <> worktree_selections <> "/*) continue ;; esac
      if [ -d \"$p\" ] && ! { [ -r \"$p\" ] && [ -x \"$p\" ]; } && [ \"$(realpath -- \"$p\")\" = \"$(pwd -P)/${entry#* }\" ]; then chmod u+rwx \"$p\" || true; fi
    done' sh
}
# Writes the files, then gives all that the checkpoint knows its permissions, also
# when a file could not be written. Until then nobody else can read a file. An
# old checkpoint has no permissions.
put_back() {
  if git rev-parse -q --verify \"refs/modes/$1\" >/dev/null; then
    failed=
    (umask 077; git checkout-index -f -z --stdin < \"$store/back\") || failed=1
    give_modes \"$1\"
    [ -z \"$failed\" ]
  else
    git checkout-index -f -z --stdin < \"$store/back\"
  fi
}
# One chmod for each mode. Zeros in front also clear the setgid of a directory.
give_modes() {
  modes ! -path . -user \"$(id -u)\" | sort -z > \"$store/modes\"
  # Leave reserved state reachable even when the saved parent mode was closed.
  if keep_admin_parent; then sed -zi '/^[0-7]* \\.kumonren$/d' \"$store/modes\"; fi
  sed -z 's/^[0-7]* //' \"$store/modes\" | sort -z > \"$store/mine\"
  git cat-file blob \"refs/modes/$1\" | sort -z | comm -z -23 - \"$store/modes\" > \"$store/differ\"
  for mode in $(sed -nz 's/^\\([0-7]\\{1,4\\}\\) .*/\\1/p' \"$store/differ\" | sort -zu | tr '\\0' ' '); do
    sed -nz \"s/^$mode //p\" \"$store/differ\" | sort -z | comm -z -12 - \"$store/mine\" | xargs -0 -r chmod \"0000$mode\" -- || failed=1
  done
}
# Moves away a directory where a file of the checkpoint was, and a file or a
# link where its directory was. Only those few start a process.
clear_the_way='
aside() { mkdir -p \"$REPLACED/$(dirname -- \"$1\")\"; mv -- \"./$1\" \"$REPLACED/$1\"; }
for p; do
  d= rest=$p
  while case $rest in */*) true ;; *) false ;; esac; do
    d=$d${rest%%/*} rest=${rest#*/}
    if [ -L \"./$d\" ] || { [ -e \"./$d\" ] && [ ! -d \"./$d\" ]; }; then aside \"$d\"; fi
    d=$d/
  done
  if [ -d \"./$p\" ] && [ ! -L \"./$p\" ]; then
    find \"./$p\" -depth -type d -empty -delete
    if [ -e \"./$p\" ]; then aside \"$p\"; fi
  fi
done
'"
