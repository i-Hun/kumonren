//// A turn that works for long gets more checkpoints than that of its start, and
//// a try that saved nothing is told.

import agent_checkpoints as checkpoints
import agent_checkpoints_test as fixture
import gleam/int
import gleam/list
import gleam/string

/// As if the last try was so many minutes ago.
fn wait(home: String, minutes: Int) -> Nil {
  let old = "touch -d '" <> int.to_string(minutes) <> " minutes ago' "
  assert fixture.sh(home, old <> ".kumonren-checkpoints/tried").0 == 0
}

fn listed(home: String) -> List(checkpoints.Saved) {
  let assert #(0, output) = fixture.sh(home, checkpoints.list_all())
  checkpoints.parse_list(output)
}

fn missed(home: String) -> List(#(String, Bool)) {
  let assert #(0, output) = fixture.sh(home, checkpoints.list_all())
  use one <- list.map(checkpoints.parse_missed(output))
  assert one.time > 0
  #(one.turn_id, one.too_large)
}

/// Hour 0 is the original, hour 1 good work and hour 2 a mistake.
pub fn files_come_back_as_they_were_during_the_turn_test() -> Nil {
  use home <- fixture.in_new_directory
  let take = checkpoints.take("turn-1")
  assert fixture.sh(home, "printf original > a\n" <> take).0 == 0
  assert fixture.sh(home, "printf good > a; printf module > b").0 == 0
  wait(home, 9)
  assert fixture.sh(home, take).0 == 0
  let assert [_] = listed(home)
  wait(home, 11)
  assert fixture.sh(home, take).0 == 0
  assert fixture.sh(home, "printf bad > a; rm b\n" <> take).0 == 0
  // Both are of this turn, and the first one has its name.
  let assert [later] =
    list.filter(listed(home), fn(one) { one.name != "turn-1" })
  let assert [_, _] = listed(home)
  assert later.turn_id == "turn-1"
  assert !later.before_restore
  assert checkpoints.is_name(later.name)
  assert checkpoints.turn_of(later.name) == "turn-1"

  let restore = checkpoints.restore(_, undo: "turn-1.undo-1")
  assert fixture.sh(home, restore(later.name)).0 == 0
  assert fixture.sh(home, "cat a b") == #(0, "goodmodule")
  assert fixture.sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-2")).0
    == 0
  assert fixture.sh(home, "cat a; test ! -e b") == #(0, "original")
  assert missed(home) == []
}

/// The name of the start is never given to files that the turn has changed.
pub fn the_start_of_a_turn_is_not_written_over_test() -> Nil {
  use home <- fixture.in_new_directory
  let take = checkpoints.take("turn-1")
  assert fixture.sh(home, "printf original > a\n" <> take).0 == 0
  assert fixture.sh(home, "printf changed > a; rm .kumonren-checkpoints/tried").0
    == 0
  assert fixture.sh(home, take).0 == 0
  assert fixture.sh(home, checkpoints.restore("turn-1", undo: "turn-1.undo-1")).0
    == 0
  assert fixture.sh(home, "cat a") == #(0, "original")
}

pub fn a_checkpoint_that_was_not_possible_is_told_test() -> Nil {
  use home <- fixture.in_new_directory
  let take = checkpoints.take("turn-1")
  assert fixture.sh(home, "for i in $(seq 70); do truncate -s 8000k f$i; done").0
    == 0
  assert fixture.sh(home, take).0 == checkpoints.too_large
  assert missed(home) == [#("turn-1", True)]
  // Another reason: the store cannot be written.
  assert fixture.sh(home, "rm f*; printf a > a").0 == 0
  wait(home, 11)
  let broken = "touch .kumonren-checkpoints/git/refs/left\n"
  assert fixture.sh(home, broken <> take).0 != 0
  assert missed(home) == [#("turn-1", False), #("turn-1", True)]
  // The next one works again, and what was missed is still told.
  assert fixture.sh(home, "rm .kumonren-checkpoints/git/refs/left").0 == 0
  wait(home, 11)
  assert fixture.sh(home, take).0 == 0
  let assert [_] = listed(home)
  assert list.length(missed(home)) == 2
}

/// A time limit kills the script in the middle.
pub fn a_checkpoint_that_was_killed_is_told_test() -> Nil {
  use home <- fixture.in_new_directory
  let halfway =
    string.replace(
      checkpoints.take("turn-1"),
      "save \"$name\"",
      "kill -9 $$\nsave \"$name\"",
    )
  assert fixture.sh(home, halfway).0 != 0
  assert missed(home) == [#("turn-1", False)]
}

pub fn a_new_sandbox_without_git_says_so_test() -> Nil {
  use home <- fixture.in_new_directory
  assert fixture.sh(home, "PATH=/nonexistent\n" <> checkpoints.list_all()).0
    == checkpoints.no_git
}

/// `at NAME MINUTE` writes a checkpoint with an age of its own.
const at =
  "export GIT_DIR=.kumonren-checkpoints/git GIT_AUTHOR_NAME=a GIT_AUTHOR_EMAIL=a GIT_COMMITTER_NAME=a GIT_COMMITTER_EMAIL=a
tree=$(git write-tree)
at() {
  commit=$(GIT_COMMITTER_DATE=\"@$((1699999200 + $2 * 60)) +0000\" git commit-tree ${3:-$tree} -m checkpoint)
  for part in checkpoints left modes; do git update-ref refs/$part/$1 $commit; done
}
"

fn names(home: String) -> List(String) {
  list.map(listed(home), fn(one) { one.name })
}

/// A day of one turn does not push out the turns before it.
pub fn long_work_leaves_the_starts_of_turns_test() -> Nil {
  use home <- fixture.in_new_directory
  assert fixture.sh(home, checkpoints.take("first")).0 == 0
  let earlier =
    "for n in $(seq 20); do at turn-$n $n; done
for n in $(seq 40); do at turn-20.at-$n $((60 + n * 10)); done"
  assert fixture.sh(home, at <> earlier).0 == 0
  assert fixture.sh(home, checkpoints.take("last")).0 == 0
  let #(work, others) = list.partition(names(home), string.contains(_, ".at-"))
  assert list.length(others) == 22
  // The twelve newest, and before them the last one of each hour.
  assert work |> list.map(string.drop_start(_, 11)) |> string.join(" ")
    == "40 39 38 37 36 35 34 33 32 31 30 29 28 23 17 11 5"
}

/// What only a forgotten checkpoint held takes no space, whether git has packed
/// it or not.
fn forgotten_is_deleted(packed: String) -> Nil {
  use home <- fixture.in_new_directory
  let git = "GIT_DIR=.kumonren-checkpoints/git git "
  assert fixture.sh(
      home,
      "head -c 3000000 /dev/urandom > big; mkdir -p .cache; cp big .cache/big",
    ).0
    == 0
  let assert #(0, hash) = fixture.sh(home, "git hash-object .cache/big")
  let held = fn() { fixture.sh(home, git <> "cat-file -e " <> hash).0 == 0 }
  assert fixture.sh(home, checkpoints.take("oldest")).0 == 0
  assert fixture.sh(home, "rm big\n" <> checkpoints.take("small")).0 == 0
  assert fixture.sh(home, git <> packed).0 == 0
  assert held()
  let more =
    "at oldest 0 'refs/checkpoints/oldest^{tree}'; for n in $(seq 48); do at turn-$n $n; done"
  assert fixture.sh(home, at <> more).0 == 0
  assert fixture.sh(home, checkpoints.take("newest")).0 == 0
  let names = names(home)
  assert list.length(names) == 50
  assert !list.contains(names, "oldest")
  assert !held()
  assert fixture.sh(home, git <> "fsck 2>/dev/null").0 == 0
}

pub fn a_forgotten_checkpoint_gives_its_space_back_test() -> Nil {
  forgotten_is_deleted("count-objects")
}

pub fn a_forgotten_checkpoint_in_a_pack_gives_its_space_back_test() -> Nil {
  forgotten_is_deleted("gc -q")
}

/// A pack is written anew at most once a day: that reads the whole store.
pub fn a_pack_is_not_written_anew_by_every_turn_test() -> Nil {
  use home <- fixture.in_new_directory
  let packs = fn() {
    fixture.sh(home, "ls .kumonren-checkpoints/git/objects/pack/*.pack")
  }
  let take = fn(turn) {
    assert fixture.sh(
        home,
        "echo " <> turn <> " > a\n" <> checkpoints.take(turn),
      ).0
      == 0
  }
  take("first")
  let many = "for n in $(seq 50); do at turn-$n $n; done; git gc -q"
  assert fixture.sh(home, at <> many).0 == 0
  let before = packs()
  take("second")
  let after = packs()
  assert after != before
  take("third")
  assert packs() == after
  let old = "touch -d '25 hours ago' .kumonren-checkpoints/packed"
  assert fixture.sh(home, old).0 == 0
  take("fourth")
  assert packs() != after
}

pub fn restores_keep_to_the_number_of_checkpoints_test() -> Nil {
  use home <- fixture.in_new_directory
  assert fixture.sh(home, "printf start > a\n" <> checkpoints.take("start")).0
    == 0
  let more =
    "at start 0 'refs/checkpoints/start^{tree}'
git update-ref refs/left/start $(git hash-object -w --stdin < /dev/null)
git update-ref refs/modes/start $(git hash-object -w --stdin < /dev/null)
for n in $(seq 49); do at turn-$n $n; done"
  assert fixture.sh(home, at <> more).0 == 0
  assert list.length(listed(home)) == 50

  // The oldest one is read before it makes room for the undo.
  let undo = "start.undo-1"
  let restore = checkpoints.restore("start", undo:)
  assert fixture.sh(home, "printf worked > a\n" <> restore).0 == 0
  assert fixture.sh(home, "cat a") == #(0, "start")
  let names = names(home)
  assert list.length(names) == 50
  assert list.contains(names, undo)
  assert !list.contains(names, "start")

  let again = checkpoints.restore(undo, undo: "start.undo-2")
  assert fixture.sh(home, again).0 == 0
  assert fixture.sh(home, "cat a") == #(0, "worked")
  assert fixture.sh(home, checkpoints.restore("start.undo-2", undo: "last")).0
    == 0
  assert fixture.sh(home, "cat a") == #(0, "start")
  assert list.length(listed(home)) == 50
}
