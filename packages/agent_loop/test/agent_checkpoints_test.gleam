//// The commands of the checkpoints run in a real shell with git. Each test
//// stays short, so that a busy machine does not run into the time limit.

import agent_checkpoints as checkpoints
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/string
import shellout

/// A project with a repository of its own and an ignored file, taken as
/// `turn-1` and then changed: one file changed, two removed, one added.
const changed =
  "mkdir -p project/src node_modules; git -C project init -q
printf one > project/src/a; printf keep > 'project/b c'; printf env > project/.env
echo '.env' > project/.gitignore; printf dep > node_modules/x"

const later =
  "printf two > project/src/a; rm 'project/b c' project/.env; mkdir new; printf n > new/file; printf changed > node_modules/x"

fn with_changes(body: fn(String) -> Nil) -> Nil {
  use home <- in_new_directory
  assert sh(home, changed).0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, later).0 == 0
  body(home)
}

pub fn the_changes_since_a_checkpoint_are_shown_test() -> Nil {
  use home <- with_changes
  // A second take of the same turn keeps the first files.
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  let assert #(0, output) = sh(home, checkpoints.changes("turn-1"))
  let found = checkpoints.parse_changes(output)
  assert list.sort(found.files, fn(a, b) { string.compare(a.path, b.path) })
    == [
      checkpoints.File("added", "new/file"),
      checkpoints.File("removed", "project/.env"),
      checkpoints.File("removed", "project/b c"),
      checkpoints.File("changed", "project/src/a"),
    ]
  assert string.contains(found.patch, "-one")
  assert string.contains(found.patch, "+two")
  assert !found.cut
}

pub fn a_restore_brings_back_changed_removed_and_added_files_test() -> Nil {
  use home <- with_changes
  assert sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-1")).0 == 0
  assert sh(
      home,
      "cat project/src/a 'project/b c' project/.env node_modules/x; test -e new/file || printf ' gone'",
    ).1
    == "onekeepenvchanged gone"

  // The restore can be undone.
  assert sh(home, checkpoints.restore("turn-1.undo-1", undo: "turn-1.undo-2")).0
    == 0
  assert sh(home, "cat project/src/a new/file; test -e project/.env || echo !").1
    == "twon!\n"
}

pub fn checkpoints_leave_only_the_root_script_mailboxes_alone_test() -> Nil {
  use home <- in_new_directory
  let git = "git --git-dir=.kumonren-checkpoints/git --work-tree=. "
  assert sh(home, checkpoints.take("first")).0 == 0
  assert sh(home, "set -e
mkdir -p .kumonren/scripts/old nested/.kumonren/scripts
chmod 711 .kumonren
printf old > .kumonren/scripts/old/result
printf old > .kumonren/preferences
printf old > .kumonren/scripts-extra
printf old > nested/.kumonren/scripts/result
" <> git <> "add -f -- .kumonren/scripts").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  let project =
    ".kumonren/preferences\n.kumonren/scripts-extra\nnested/.kumonren/scripts/result\n"
  assert sh(home, git <> "ls-tree -r --name-only refs/checkpoints/turn-1")
    == #(0, project)

  assert sh(
      home,
      "set -e
rm -r .kumonren/scripts/old
mkdir .kumonren/scripts/current
chmod 700 .kumonren .kumonren/scripts/current
printf live > .kumonren/scripts/current/result
for f in .kumonren/preferences .kumonren/scripts-extra nested/.kumonren/scripts/result; do printf new > \"$f\"; done",
    ).0
    == 0
  let assert #(0, output) = sh(home, checkpoints.changes("turn-1"))
  let found = checkpoints.parse_changes(output)
  assert found.files
    == [
      checkpoints.File("changed", ".kumonren/preferences"),
      checkpoints.File("changed", ".kumonren/scripts-extra"),
      checkpoints.File("changed", "nested/.kumonren/scripts/result"),
    ]
  assert !string.contains(found.patch, ".kumonren/scripts/old")
  assert !string.contains(found.patch, ".kumonren/scripts/current")

  restored(home)
  assert sh(
      home,
      "set -e
test ! -e .kumonren/scripts/old
cat .kumonren/preferences .kumonren/scripts-extra nested/.kumonren/scripts/result .kumonren/scripts/current/result
stat -c %a .kumonren .kumonren/scripts/current",
    )
    == #(0, "oldoldoldlive700\n700\n")
  assert sh(
      home,
      git <> "ls-tree -r --name-only refs/checkpoints/turn-1.undo-1",
    )
    == #(0, project)
}

pub fn a_restore_leaves_a_script_mailbox_under_a_conflicting_path_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "ln -s missing .kumonren; printf old > ordinary").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(
      home,
      "set -e
rm .kumonren
mkdir -p .kumonren/scripts/live
printf live > .kumonren/scripts/live/result
chmod 000 .kumonren
printf new > ordinary",
    ).0
    == 0
  restored(home)
  let check =
    "set -e; stat -c %a .kumonren; chmod 700 .kumonren; cat ordinary .kumonren/scripts/live/result"
  assert sh(home, check) == #(0, "0\noldlive")
}

/// Git that is killed while it writes leaves these behind.
pub fn a_lock_of_a_killed_git_does_not_stop_later_checkpoints_test() -> Nil {
  use home <- with_changes
  let store = ".kumonren-checkpoints/git/"
  assert sh(
      home,
      "touch "
        <> store
        <> "index.lock "
        <> store
        <> "packed-refs.lock "
        <> store
        <> "refs/checkpoints/turn-2.lock",
    ).0
    == 0
  assert sh(home, checkpoints.changes("turn-1")).0 == 0
  assert sh(home, "touch " <> store <> "index.lock").0 == 0
  assert sh(home, checkpoints.take("turn-2")).0 == 0
  assert sh(home, "touch " <> store <> "index.lock").0 == 0
  assert sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-1")).0 == 0
  assert sh(home, "cat project/src/a").1 == "one"
}

pub fn the_checkpoints_are_listed_with_their_time_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, checkpoints.list_all()) == #(0, "")
  assert sh(home, "printf a > a").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-7")).0 == 0
  let assert #(0, output) = sh(home, checkpoints.list_all())
  let listed = checkpoints.parse_list(output)
  assert list.map(listed, fn(saved) {
      #(saved.name, saved.turn_id, saved.before_restore)
    })
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
    == [
      #("turn-1", "turn-1", False),
      #("turn-1.undo-7", "turn-1", True),
    ]
  assert list.all(listed, fn(saved) { saved.time > 0 })
}

pub fn the_repository_of_the_person_does_not_see_the_checkpoints_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "git init -q; printf a > a").0 == 0
  let before = sh(home, "git status --porcelain")
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, "git status --porcelain") == before
}

pub fn a_name_with_other_letters_is_shown_as_it_is_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, "printf a > файл").0 == 0
  let assert #(0, output) = sh(home, checkpoints.changes("turn-1"))
  assert checkpoints.parse_changes(output).files
    == [checkpoints.File("added", "файл")]
}

pub fn an_unknown_checkpoint_has_its_own_exit_code_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, checkpoints.changes("none")).0 == checkpoints.unknown
  assert sh(home, checkpoints.restore("none", undo: "none.undo-1")).0
    == checkpoints.unknown
}

pub fn a_sandbox_without_git_has_its_own_exit_code_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "PATH=/nonexistent\n" <> checkpoints.take("turn-1")).0
    == checkpoints.no_git
}

/// The same turn must not save files that it has changed already.
pub fn too_large_files_are_not_taken_later_in_the_turn_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "for i in $(seq 70); do truncate -s 8000k f$i; done").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == checkpoints.too_large
  assert sh(home, "rm f*").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  let assert #(0, output) = sh(home, checkpoints.list_all())
  assert checkpoints.parse_list(output) == []
}

/// A git that goes on in the background would keep the lock.
pub fn the_lock_is_free_after_a_take_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "printf a > a").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  // Make the next take collect garbage.
  assert sh(
      home,
      "git --git-dir=.kumonren-checkpoints/git config gc.auto 1; for i in $(seq 1500); do echo $i > n$i; done",
    ).0
    == 0
  assert sh(home, checkpoints.take("turn-2")).0 == 0
  assert sh(home, "flock -n .kumonren-checkpoints/lock true").0 == 0
}

/// Grows a file to more than a checkpoint takes.
const big = "truncate -s 9000k "

fn restored(home: String) -> Nil {
  assert sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-1")).0 == 0
}

pub fn a_file_that_grew_too_large_is_restored_and_kept_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "printf small > data.log; printf one > a").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, big <> "data.log; printf two > a").0 == 0
  let assert #(0, output) = sh(home, checkpoints.changes("turn-1"))
  let found = checkpoints.parse_changes(output)
  assert list.contains(found.files, checkpoints.File("changed", "data.log"))
  restored(home)
  assert sh(home, "cat data.log a") == #(0, "smallone")
  assert sh(
      home,
      "stat -c %s .kumonren-checkpoints/replaced/turn-1.undo-1/data.log",
    )
    == #(0, "9216000\n")
}

pub fn a_file_that_was_left_out_is_not_deleted_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, big <> "big.db").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(home, "printf few > big.db").0 == 0
  let assert #(0, output) = sh(home, checkpoints.changes("turn-1"))
  assert checkpoints.parse_changes(output).files == []
  restored(home)
  assert sh(home, "cat big.db") == #(0, "few")
}

pub fn a_file_that_became_a_directory_is_restored_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "printf file > p").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(
      home,
      "rm p; mkdir -p p/node_modules; printf dep > p/node_modules/x; printf y > p/y",
    ).0
    == 0
  restored(home)
  assert sh(
      home,
      "cat p .kumonren-checkpoints/replaced/turn-1.undo-1/p/node_modules/x",
    )
    == #(0, "filedep")
}

pub fn too_many_new_files_do_not_hold_back_a_restore_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "printf one > a; printf gone > b").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(
      home,
      "printf two > a; rm b; for i in $(seq 70); do truncate -s 8000k f$i; done",
    ).0
    == 0
  let assert #(0, output) = sh(home, checkpoints.changes("turn-1"))
  let found = checkpoints.parse_changes(output)
  assert found.files
    == [checkpoints.File("changed", "a"), checkpoints.File("removed", "b")]
  assert string.contains(found.patch, "new files are not listed")
  restored(home)
  // What cannot be saved as a checkpoint is not deleted.
  assert sh(
      home,
      "cat a b .kumonren-checkpoints/replaced/turn-1.undo-1/a; ls f* | wc -l",
    )
    == #(0, "onegonetwo70\n")
}

pub fn settings_planted_in_the_checkpoints_run_nothing_test() -> Nil {
  use home <- in_new_directory
  assert sh(home, "printf a > a").0 == 0
  assert sh(home, checkpoints.take("turn-1")).0 == 0
  assert sh(
      home,
      "cd .kumonren-checkpoints/git
printf '[core]\\n\\tfsmonitor = touch pwned\\n[filter \"x\"]\\n\\tclean = touch pwned; cat\\n\\tsmudge = touch pwned; cat\\n' >> config
printf '* filter=x\\n' > info/attributes",
    ).0
    == 0
  assert sh(home, "printf b > a").0 == 0
  assert sh(home, checkpoints.take("turn-2")).0 == 0
  assert sh(home, checkpoints.changes("turn-1")).0 == 0
  assert sh(home, checkpoints.list_all()).0 == 0
  restored(home)
  assert sh(home, "test ! -e pwned && ! ls -R . | grep -q pwned").0 == 0
}

/// The tools of a restore as stand-ins which note each start.
const stand_ins =
  "mkdir bin work
for tool in cp dirname find git mkdir mv rm rmdir sh stat; do
  printf '#!/bin/sh\\necho >> %s/log\\nexec %s \"$@\"\\n' \"$PWD\" \"$(command -v $tool)\" > bin/$tool
done
chmod +x bin/*"

/// How many processes `changes` and `restore` start when each of `files`
/// files was changed, removed or added.
fn started(files: Int, then: String) -> String {
  let each = "for i in $(seq " <> int.to_string(files) <> "); do "
  let noted = fn(command) { "export PATH=\"$PWD/../bin:$PATH\"\n" <> command }
  let count = process.new_subject()
  in_new_directory(fn(home) {
    assert sh(home, stand_ins).0 == 0
    let work = home <> "/work"
    assert sh(work, "mkdir d; " <> each <> "echo a > d/$i; echo a > g$i; done").0
      == 0
    assert sh(work, checkpoints.take("turn-1")).0 == 0
    let later = each <> "echo b > d/$i; rm g$i; mkdir n$i; echo b > n$i/f; done"
    assert sh(work, later <> then).0 == 0
    assert sh(work, noted(checkpoints.changes("turn-1"))).0 == 0
    assert sh(work, noted(checkpoints.restore("turn-1", undo: "turn-1.undo-1"))).0
      == 0
    assert sh(work, "cat d/1 g1") == #(0, "a\na\n")
    process.send(count, sh(home, "wc -l < log").1)
  })
  let assert Ok(lines) = process.receive(count, 0)
  lines
}

pub fn a_restore_starts_no_process_for_each_file_test() -> Nil {
  assert started(2, "") == started(20, "")
}

/// More bytes than a checkpoint takes, so there is no undo.
pub fn a_restore_without_an_undo_starts_no_process_for_each_file_test() -> Nil {
  let over = "; for i in $(seq 70); do truncate -s 8000k big$i; done"
  assert started(2, over) == started(20, over)
}

pub fn a_checkpoint_name_is_one_safe_word_test() -> Nil {
  assert checkpoints.is_name("abc-DEF_1.undo-2")
  list.each(["", "a b", "a;b", "../x", "a..b", ".a", "a.", "a/b"], fn(text) {
    assert !checkpoints.is_name(text)
  })
}

pub fn sh(home: String, command: String) -> #(Int, String) {
  case shellout.command("bash", ["-c", command], in: home, opt: []) {
    Ok(output) -> #(0, output)
    Error(#(code, output)) -> #(code, output)
  }
}

pub fn in_new_directory(test_body: fn(String) -> Nil) -> Nil {
  let assert Ok(path) = shellout.command("mktemp", ["-d"], in: ".", opt: [])
  let path = string.trim(path)
  test_body(path)
  let assert Ok(_) = shellout.command("rm", ["-rf", path], in: ".", opt: [])
  Nil
}
