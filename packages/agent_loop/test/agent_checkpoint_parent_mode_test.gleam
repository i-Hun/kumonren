import agent_checkpoints as checkpoints
import agent_checkpoints_test as checkpoint_fixture
import shellout

pub fn a_closed_mailbox_parent_keeps_its_entry_mode_on_restore_test() -> Nil {
  assert restore_parent(mailbox, "", inspect_mailbox)
    == Ok("0\n0\nsaved mailbox")
}

pub fn a_closed_parent_without_a_mailbox_gets_the_saved_mode_test() -> Nil {
  assert restore_parent("", "", "stat -c %a .kumonren; cat .kumonren/prefs")
    == Ok("0\n711\nsaved ")
}

pub fn a_failed_restore_still_closes_the_mailbox_parent_test() -> Nil {
  assert restore_parent(mailbox, deny_read_tree(""), inspect_mailbox)
    == Ok("23\n0\nlater mailbox")
}

pub fn a_failed_restore_never_chmods_a_replacement_mailbox_parent_test() -> Nil {
  let replace =
    "mv .kumonren original
mkdir -p .kumonren/scripts
chmod 751 .kumonren
printf replacement > .kumonren/scripts/mailbox"
  assert restore_parent(mailbox, deny_read_tree(replace), inspect_replacement)
    == Ok("23\n751\nreplacement")
}

pub fn a_failed_restore_never_chmods_through_a_parent_symlink_test() -> Nil {
  let replace =
    "mv .kumonren original
mkdir -p replacement/scripts
chmod 751 replacement
printf replacement > replacement/scripts/mailbox
ln -s replacement .kumonren"
  assert restore_parent(mailbox, deny_read_tree(replace), inspect_replacement)
    == Ok("23\n751\nreplacement")
}

pub fn restoring_sandbox_home_does_not_reset_worktree_selection_test() -> Nil {
  use home <- checkpoint_fixture.in_new_directory
  assert checkpoint_fixture.sh(
      home,
      "mkdir -p .kumonren/worktrees/conversation .kumonren-worktree-selections/conversation
printf first > .kumonren-worktree-selections/conversation/selected
printf old > regular",
    ).0
    == 0
  assert checkpoint_fixture.sh(home, checkpoints.take("turn-1")).0 == 0
  assert checkpoint_fixture.sh(
      home,
      "printf second > .kumonren-worktree-selections/conversation/selected
printf saved > .kumonren/worktrees/conversation/edit
printf new > regular",
    ).0
    == 0
  let assert #(0, diff) =
    checkpoint_fixture.sh(home, checkpoints.changes("turn-1"))
  assert checkpoints.parse_changes(diff).files
    == [checkpoints.File("changed", "regular")]
  assert checkpoint_fixture.sh(
      home,
      checkpoints.restore("turn-1", undo: "turn-1.undo-1"),
    ).0
    == 0
  assert checkpoint_fixture.sh(
      home,
      "cat regular .kumonren-worktree-selections/conversation/selected .kumonren/worktrees/conversation/edit",
    )
    == #(0, "oldsecondsaved")
}

const mailbox =
  "mkdir .kumonren/scripts
printf mailbox > .kumonren/scripts/mailbox"

const inspect_mailbox =
  "stat -c %a .kumonren
chmod u+rwx .kumonren
cat .kumonren/prefs .kumonren/scripts/mailbox"

const inspect_replacement =
  "stat -Lc %a .kumonren; cat .kumonren/scripts/mailbox"

fn deny_read_tree(before_exit: String) -> String {
  "mkdir .kumonren-checkpoints/bin
export TEST_GIT=$(command -v git)
cat > .kumonren-checkpoints/bin/git <<'WRAPPER'
#!/bin/sh
if [ \"$1\" = read-tree ]; then
" <> before_exit <> "
exit 23
fi
exec \"$TEST_GIT\" \"$@\"
WRAPPER
chmod +x .kumonren-checkpoints/bin/git
export PATH=\"$PWD/.kumonren-checkpoints/bin:$PATH\""
}

fn restore_parent(
  extra: String,
  before_restore: String,
  inspect: String,
) -> Result(String, #(Int, String)) {
  let setup = "set -e
home=$(mktemp -d -p \"$PWD/build\" parent-mode.XXXXXXXX)
trap 'for d in \"$home/.kumonren\" \"$home/original\"; do
  if [ ! -L \"$d\" ] && [ -d \"$d\" ]; then chmod u+rwx \"$d\"; fi
done; rm -rf -- \"$home\"' EXIT
cd \"$home\"
mkdir .kumonren
chmod 0711 .kumonren
printf 'saved ' > .kumonren/prefs
bash -c \"$1\"
printf 'later ' > .kumonren/prefs
" <> extra <> "
chmod 000 .kumonren
" <> before_restore <> "
set +e
bash -c \"$2\"
status=$?
set -e
printf '%s\\n' \"$status\"
" <> inspect
  shellout.command(
    "bash",
    [
      "-c",
      setup,
      "checkpoint",
      checkpoints.take("turn-1"),
      checkpoints.restore("turn-1", undo: "turn-1.undo-1"),
    ],
    in: ".",
    opt: [],
  )
}
