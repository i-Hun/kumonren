//// What a checkpoint does with files that vanish or cannot be read, and with
//// permissions. The commands run in a real shell with git.

import agent_checkpoints as checkpoints
import agent_loop/real_shell
import gleam/string

fn sh(home: String, command: String) -> #(Int, String) {
  let output = real_shell.shell(home, command, 60)
  #(output.exit_code, output.text)
}

fn restored(home: String) -> Nil {
  assert sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-1")).0 == 0
}

/// A shell in `work` whose git runs `first` once, just before it reads files.
fn while_scanned(
  home: String,
  first: String,
  command: String,
) -> #(Int, String) {
  let git =
    "mkdir -p bin work; printf '%s\\n' '#!/bin/bash' "
    <> "'case \"$*\" in *update-index*--add*) [ -e "
    <> home
    <> "/done ] || { touch "
    <> home
    <> "/done; "
    <> first
    <> "; } ;; esac' \"exec $(command -v git) \\\"\\$@\\\"\" > bin/git; chmod +x bin/git"
  assert sh(home, git).0 == 0
  sh(home <> "/work", "export PATH=\"$PWD/../bin:$PATH\"\n" <> command)
}

pub fn a_file_that_vanishes_during_the_scan_does_not_cost_the_checkpoint_test() -> Nil {
  use home <- real_shell.in_directory
  let work = home <> "/work"
  assert sh(home, "mkdir -p work/d; echo one > work/a; echo b > work/d/gone").0
    == 0
  assert while_scanned(home, "rm d/gone", checkpoints.take("turn-1")).0 == 0
  // It comes back, as when an editor saves it. Nothing kept it, so it stays.
  assert sh(work, "echo two > a; echo new > d/gone; echo c > d/added").0 == 0
  let assert #(0, output) = sh(work, checkpoints.changes("turn-1"))
  assert checkpoints.parse_changes(output).files
    == [checkpoints.File("changed", "a"), checkpoints.File("added", "d/added")]
  restored(work)
  assert sh(work, "cat a d/gone; ls d") == #(0, "one\nnew\ngone\n")
}

pub fn a_file_that_becomes_a_directory_during_the_scan_does_not_cost_the_checkpoint_test() -> Nil {
  use home <- real_shell.in_directory
  let work = home <> "/work"
  assert sh(home, "mkdir work; echo one > work/a; echo b > work/b").0 == 0
  let change = "rm b; mkdir b; echo c > b/c"
  assert while_scanned(home, change, checkpoints.take("turn-1")).0 == 0
  assert sh(work, "echo two > a; rm b/c").0 == 0
  restored(work)
  assert sh(work, "cat a b/c") == #(0, "one\nc\n")
}

/// What the undo could not hold must not be lost by the restore.
pub fn a_file_that_vanishes_from_the_undo_is_kept_aside_test() -> Nil {
  use home <- real_shell.in_directory
  let work = home <> "/work"
  assert sh(home, "mkdir work; echo one > work/a").0 == 0
  assert sh(work, checkpoints.take("turn-1")).0 == 0
  assert sh(work, "echo two > a; echo new > b; echo c > c").0 == 0
  // Both are there again when the restore compares.
  let restore =
    checkpoints.restore("turn-1", undo: "turn-1.undo-1")
    |> string.replace(
      "compare turn-1\n",
      "mv ../a a; mv ../b b\ncompare turn-1\n",
    )
  assert while_scanned(home, "mv a b ..", restore).0 == 0
  assert sh(work, "test ! -e c").0 == 0
  assert sh(work, "cat a b .kumonren-checkpoints/replaced/turn-1.undo-1/a")
    == #(0, "one\nnew\ntwo\n")
}

/// Modes do not stop root, so the tests of a file that cannot be read run as
/// somebody else.
fn as_person(home: String, command: String) -> #(Int, String) {
  let person =
    "[ \"$(id -u)\" != 0 ] || { chown -R 65534:65534 .
exec setpriv --reuid=65534 --regid=65534 --clear-groups bash -c \"$command\"; }
eval \"$command\""
  sh(home, "command=$(cat <<'END'\n" <> command <> "\nEND\n)\n" <> person)
}

pub fn a_file_that_cannot_be_read_does_not_cost_the_checkpoint_test() -> Nil {
  use home <- real_shell.in_directory
  assert as_person(
      home,
      "echo one > a; echo s > secret; echo k > key; chmod 000 secret",
    ).0
    == 0
  assert as_person(home, checkpoints.take("turn-1")).0 == 0
  // The file that was left out can be read now, and one that was kept cannot.
  assert as_person(home, "echo two > a; chmod 600 secret; chmod 000 key").0 == 0
  let assert #(0, output) = as_person(home, checkpoints.changes("turn-1"))
  assert checkpoints.parse_changes(output).files
    == [checkpoints.File("changed", "a"), checkpoints.File("changed", "key")]
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert as_person(home, restore).0 == 0
  assert as_person(home, "cat a key secret") == #(0, "one\nk\ns\n")
}

pub fn files_below_a_directory_that_cannot_be_read_stay_test() -> Nil {
  use home <- real_shell.in_directory
  // The last one can be listed, but nothing in it can be opened.
  let closed =
    "echo one > a; mkdir -p 'shut *' 'shut b' list; echo s > 'shut */s'; echo b > 'shut b/b'
echo l > list/l; ln -s l list/link; chmod 000 'shut *'; chmod 444 list"
  assert as_person(home, closed).0 == 0
  assert as_person(home, checkpoints.take("turn-1")).0 == 0
  // They can be read now.
  assert as_person(
      home,
      "echo two > a; chmod 755 'shut *' list; echo new > 'shut */new'; echo c > 'shut b/c'",
    ).0
    == 0
  let assert #(0, output) = as_person(home, checkpoints.changes("turn-1"))
  assert checkpoints.parse_changes(output).files
    == [
      checkpoints.File("changed", "a"),
      checkpoints.File("added", "shut b/c"),
    ]
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert as_person(home, restore).0 == 0
  assert as_person(home, "cat a 'shut *'/* list/*; ls 'shut b'")
    == #(0, "one\nnew\ns\nl\nl\nb\n")
}

// The path of a closed directory can lead through a link by now. A restore must
// not open what the link points to: the checkpoint knows nothing about it.
pub fn a_restore_does_not_open_a_directory_through_a_link_test() -> Nil {
  use home <- real_shell.in_directory
  assert as_person(
      home,
      "mkdir -p a/b v/b; echo f > a/b/f; echo s > v/b/s; chmod 000 v/b",
    ).0
    == 0
  assert as_person(home, checkpoints.take("turn-1")).0 == 0
  assert as_person(home, "rm -r a; ln -s v a").0 == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert as_person(home, restore).0 == 0
  let probe = as_person(home, "stat -c %a v/b; cat a/b/f")
  assert as_person(home, "chmod 700 v/b").0 == 0
  assert probe == #(0, "0\nf\n")
}

pub fn a_directory_that_cannot_be_read_does_not_hold_back_a_restore_test() -> Nil {
  use home <- real_shell.in_directory
  assert as_person(home, "echo one > a; mkdir -p d/e; echo e > d/e/f").0 == 0
  assert as_person(home, checkpoints.take("turn-1")).0 == 0
  // One is new, the others were in the checkpoint.
  assert as_person(
      home,
      "echo two > a; mkdir n; echo n > n/n; echo x > d/e/f; echo x > d/e/x; chmod 000 n d/e d",
    ).0
    == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert as_person(home, restore).0 == 0
  assert as_person(home, "cat a d/e/f; stat -c %a n; chmod 700 n; cat n/n")
    == #(0, "one\ne\n0\nn\n")
  // The undo could not hold these.
  assert as_person(
      home,
      "cat d/e/x .kumonren-checkpoints/replaced/turn-1.undo-1/d/e/f",
    )
    == #(0, "x\nx\n")
}

/// Runs `command` in `work`. The first `find` whose arguments match `walk`
/// meets two directories, and what it sees first removes the other.
fn while_walked(home: String, walk: String, command: String) -> #(Int, String) {
  let twin = fn(one, other) {
    "-path ./twins/" <> one <> " -exec rm -rf twins/" <> other <> " ';'"
  }
  let find =
    "mkdir -p bin work/twins/one work/twins/two; rm -f done; cat > bin/find <<'END'
#!/bin/bash
PATH=${PATH#*:}
case \"$*\" in "
    <> walk
    <> ") if mkdir ../done 2>/dev/null; then
  shift
  "
    <> "find . '(' '(' "
    <> twin("one", "two")
    <> " -o "
    <> twin("two", "one")
    <> " ')' -false ')' -o \"$@\"
  code=$?; echo $code > ../code; exit $code
fi ;; esac
exec "
    <> "find \"$@\"
END
chmod +x bin/find"
  assert sh(home, find).0 == 0
  let ran = sh(home <> "/work", "PATH=\"$PWD/../bin:$PATH\"\n" <> command)
  // The walk did meet something that had vanished.
  assert sh(home, "cat code; rm -r done code") == #(0, "1\n")
  ran
}

fn vanishing(walk: String) -> Nil {
  use home <- real_shell.in_directory
  let work = home <> "/work"
  assert sh(home, "mkdir work; echo one > work/a; chmod 640 work/a").0 == 0
  assert while_walked(home, walk, checkpoints.take("turn-1")).0 == 0
  assert sh(work, "echo two > a; chmod 600 a").0 == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert while_walked(home, walk, restore).0 == 0
  assert sh(work, "cat a; stat -c %a a") == #(0, "one\n640\n")
}

pub fn a_directory_that_vanishes_while_left_out_files_are_noted_test() -> Nil {
  vanishing("*'! -size'*")
}

pub fn a_directory_that_vanishes_while_permissions_are_noted_test() -> Nil {
  vanishing("*%m*")
}

pub fn a_restore_that_cannot_write_a_file_gives_permissions_back_test() -> Nil {
  use home <- real_shell.in_directory
  assert as_person(
      home,
      "umask 022; mkdir d; for f in a d/b z; do echo $f > $f; done; chmod 755 z",
    ).0
    == 0
  assert as_person(home, checkpoints.take("turn-1")).0 == 0
  assert as_person(home, "rm a z; echo 2 > d/b; chmod 555 d").0 == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert as_person(home, restore).0 == 1
  assert as_person(home, "cat a d/b z; stat -c '%a %n' a d z")
    == #(0, "a\n2\nz\n644 a\n755 d\n755 z\n")
  // The directory can be written now.
  let again = checkpoints.restore("turn-1", undo: "turn-1.undo-2")
  assert as_person(home, again).0 == 0
  assert as_person(home, "cat d/b") == #(0, "d/b\n")
}

pub fn a_restore_needs_no_perl_test() -> Nil {
  use home <- real_shell.in_directory
  let perl = "mkdir bin; printf '#!/bin/sh\\nexit 127\\n' > bin/perl"
  assert sh(home, perl <> "; chmod +x bin/perl").0 == 0
  assert sh(home, "echo one > 'a b'; chmod 640 'a b'; mkdir s; chmod 755 s").0
    == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, "echo two > 'a b'; chmod 600 'a b'; chmod 2755 s").0 == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert sh(home, "PATH=\"$PWD/bin:$PATH\"\n" <> restore).0 == 0
  assert sh(home, "cat 'a b'; stat -c %a 'a b' s") == #(0, "one\n640\n755\n")
}

const modes = "stat -c '%a %n' key .ssh .ssh/id run open"

pub fn a_restore_keeps_the_permissions_test() -> Nil {
  use home <- real_shell.in_directory
  assert sh(
      home,
      "umask 022; mkdir .ssh; for f in key .ssh/id run open; do echo $f > $f; done
chmod 600 key; chmod 400 .ssh/id; chmod 700 .ssh; chmod 750 run; chmod 664 open",
    ).0
    == 0
  let kept = "600 key\n700 .ssh\n400 .ssh/id\n750 run\n664 open\n"
  assert sh(home, modes) == #(0, kept)
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  // One changed, one replaced, one opened to all, and a directory removed.
  assert sh(
      home,
      "echo 2 > key; chmod 644 key; rm -r .ssh; rm run; echo 2 > run; chmod 666 open",
    ).0
    == 0
  restored(home)
  assert sh(home, modes) == #(0, kept)
  // The undo has permissions of its own.
  assert sh(home, checkpoints.restore("turn-1.undo-1", undo: "turn-1.undo-2")).0
    == 0
  assert sh(home, "stat -c %a key open") == #(0, "644\n666\n")
}

/// Another program must not read a key while it comes back.
pub fn a_restored_key_is_never_open_to_others_test() -> Nil {
  use home <- real_shell.in_directory
  let work = home <> "/work"
  assert sh(home, "mkdir work; echo k > work/key; chmod 600 work/key").0 == 0
  assert sh(work, checkpoints.take("turn-1")).0 == 0
  assert sh(work, "rm key").0 == 0
  let git =
    "mkdir bin; printf '#!/bin/bash\\n%s \"$@\" || exit\\ncase \"$*\" in checkout-index*) stat -c %%a key > ../seen ;; esac\\n' \"$(command -v git)\" > bin/git; chmod +x bin/git"
  assert sh(home, git).0 == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert sh(work, "export PATH=\"$PWD/../bin:$PATH\"\n" <> restore).0 == 0
  assert sh(home, "cat seen") == #(0, "600\n")
}

/// A checkpoint from before permissions were kept.
pub fn an_old_checkpoint_without_permissions_is_restored_test() -> Nil {
  use home <- real_shell.in_directory
  assert sh(home, "umask 022; mkdir d; echo one > d/a").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(
      home,
      "git --git-dir=.kumonren-checkpoints/git update-ref -d refs/modes/turn-1; rm -r d",
    ).0
    == 0
  let restore = checkpoints.restore("turn-1", undo: "turn-1.undo-1")
  assert sh(home, "umask 022\n" <> restore).0 == 0
  assert sh(home, "cat d/a; stat -c %a d d/a") == #(0, "one\n755\n644\n")
}
