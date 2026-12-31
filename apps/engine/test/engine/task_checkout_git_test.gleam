//// Exercise the exact commands delivered to the launcher, with no user Git
//// configuration, credentials or network. All repositories here are disposable.

import agent_loop
import engine/commands
import engine/fake_sandbox
import engine/launcher
import engine/personal
import engine/personal_script
import engine/plugins
import engine/tools
import engine/worktree_scope
import gleam/json
import gleam/string
import shellout

pub fn shell(
  dir: String,
  script: String,
  arguments: List(String),
) -> Result(String, #(Int, String)) {
  shellout.command(
    run: "/usr/bin/env",
    with: [
      "-i",
      "PATH=/usr/bin:/bin",
      "HOME=/dev/null",
      "GIT_CONFIG_NOSYSTEM=1",
      "GIT_ALLOW_PROTOCOL=file",
      "GIT_AUTHOR_NAME=Test",
      "GIT_AUTHOR_EMAIL=test@example.invalid",
      "GIT_COMMITTER_NAME=Test",
      "GIT_COMMITTER_EMAIL=test@example.invalid",
      "timeout",
      "10",
      "bash",
      "-euo",
      "pipefail",
      "-c",
      script,
      "test",
      ..arguments
    ],
    in: dir,
    opt: [],
  )
}

const setup =
  "git init -q --template= project
cd project
printf original > same
head -c 131072 /dev/zero > large
git add same large
git commit -qm base
git rev-parse HEAD
printf newer > same
git commit -qam newer
printf dirty > same
mkdir -p .git/hooks
printf '#!/bin/sh\\nexit 1\\n' > .git/hooks/post-checkout
chmod +x .git/hooks/post-checkout"

pub fn fixture(check: fn(String, String) -> Nil) -> Nil {
  let assert Ok(path) = shell(".", "mktemp -d build/checkout.XXXXXXXX", [])
  let dir = string.trim(path)
  let assert Ok(base) = shell(dir, setup, [])
  check(dir, string.trim(base))
  let assert Ok(_) = shell(".", "rm -rf -- \"$1\"", [dir])
  Nil
}

fn root(task: String) -> String {
  ".kumonren/tasks/" <> tools.digest(task)
}

/// The launcher runs the generated command as $1. A scenario can also retain
/// it and start a second copy concurrently or interrupt the first one.
fn invoke(
  dir: String,
  task: String,
  commit: String,
  scenario: String,
) -> String {
  let send = fn(_) {
    let item =
      json.object([
        #("id", json.string(task)),
        #("status", json.string("running")),
        #("model", json.string(personal_script.claimed.model)),
      ])
    Ok(#(200, json.to_string(json.object([#("task", item)]))))
  }
  let door = commands.start(open: 0)
  let launcher =
    launcher.Launcher(
      start: fn() { panic as "already running" },
      stop: fn() { panic as "unexpected stop" },
      state: fn() { Ok(launcher.Running) },
      keyed: fn(_, _, _) { panic as "unexpected keyed command" },
      resume_keyed: fn(_) { panic as "unexpected keyed resume" },
      run: fn(command, _) {
        // A scenario is about the command of the checkout alone.
        let ran = case
          fake_sandbox.is_checkpoint(command)
          || command == plugins.load_command()
        {
          True -> Ok("")
          False -> shell(dir, scenario, [command, root(task), commit])
        }
        let #(code, text) = case ran {
          Ok(text) -> #(0, text)
          Error(problem) -> problem
        }
        Ok(agent_loop.sandbox_output(
          text:,
          exit_code: code,
          ending: agent_loop.exited,
          extent: agent_loop.whole,
        ))
      },
    )
  let agent =
    personal.assignment(
      send,
      personal_script.claimed,
      launcher,
      door,
      worktree_scope.Home,
    )
  let args =
    json.object([#("task", json.string(task)), #("commit", json.string(commit))])
  let report =
    agent.execute(agent_loop.tool_call(
      "checkout",
      "task_checkout",
      json.to_string(args),
    ))
  assert commands.close(door) == 0
  commands.end(door)
  agent_loop.report_outcome(report)
}

const run = "bash -c \"$1\""

pub fn concurrent_edits_cancel_and_resume_without_crossing_tasks_test() -> Nil {
  use dir, base <- fixture
  let a = "../a; touch injected"
  let b = "b"
  assert invoke(
      dir,
      a,
      base,
      "printf %s \"$1\" > first
bash first & left=$!
bash first & right=$!
wait $left
wait $right",
    )
    == "returned"
  assert invoke(
      dir,
      b,
      base,
      "GIT_DIR=project/.git GIT_WORK_TREE=project GIT_INDEX_FILE=project/.git/index GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=$PWD/project/.git/hooks bash -c \"$1\"",
    )
    == "returned"
  let edits =
    "a=$1/work b=$2/work
[[ ! -e injected && $a != $b ]]
[[ $(git -C $a branch --show-current) == task-${1##*/} ]]
[[ $(git -C $b branch --show-current) == task-${2##*/} ]]
for tree in $a $b; do
  [[ $(cat $tree/same) == original && $(git -C $tree rev-parse HEAD) == $3 ]]
  [[ -z $(git -C $tree remote) && ! -e $tree/.git/commondir ]]
  [[ -z $(find $tree -type f -links +1 -print -quit) ]]
done
mkfifo ready blocked
here=$PWD
(
  cd $a
  printf staged > same
  git add same
  printf left > same
  printf saved > extra
  printf 'ready\\n' > $here/ready
  read -r line < $here/blocked
) & writer=$!
(
  cd $b
  printf right > same
  read -r line < $here/ready
  [[ $(cat same) == right ]]
  git commit -qam right
) & other=$!
wait $other
kill -TERM $writer
wait $writer || [[ $? == 143 ]]
bash first"
  let assert Ok(_) = shell(dir, edits, [root(a), root(b), base])
  assert invoke(dir, b, base, run) == "returned"
  let assert Ok(contents) =
    shell(
      dir,
      "cat $1/work/same $1/work/extra; git -C $1/work show :same; git -C $2/work show HEAD:same; cat project/same; git -C project show :same",
      [root(a), root(b)],
    )
  assert contents == "leftsavedstagedrightdirtynewer"
}

pub fn missing_object_does_not_pin_the_task_test() -> Nil {
  use dir, base <- fixture
  assert invoke(dir, "a", string.repeat("0", 40), run) == "errored"
  assert invoke(dir, "a", base, run) == "returned"
}

pub fn a_blob_does_not_pin_the_task_test() -> Nil {
  use dir, base <- fixture
  let assert Ok(blob) = shell(dir, "git -C project rev-parse HEAD:same", [])
  assert invoke(dir, "a", string.trim(blob), run) == "errored"
  assert invoke(dir, "a", base, run) == "returned"
  let assert Ok(_) = shell(dir, "mv project offline", [])
  assert invoke(dir, "a", base, run) == "returned"
}

pub fn interrupted_owner_write_does_not_block_retry_test() -> Nil {
  use dir, base <- fixture
  // The first regular file write opens the marker but cannot write a byte.
  assert invoke(dir, "a", base, "ulimit -c 0; ulimit -f 0; bash -c \"$1\"")
    == "errored"
  let marker = "find $1 -type f -name owner -empty -print"
  let assert Ok(partial) = shell(dir, marker, [root("a")])
  assert partial != ""
  assert invoke(dir, "a", base, run) == "returned"
  assert shell(dir, marker, [root("a")]) == Ok(partial)
}

pub fn interrupted_checkout_publishes_nothing_then_recovers_only_its_stage_test() -> Nil {
  use dir, base <- fixture
  // The file limit kills Git while it is writing the large work file.
  assert invoke(dir, "a", base, "ulimit -c 0; ulimit -f 32; bash -c \"$1\"")
    == "errored"
  let assert Ok(_) =
    shell(
      dir,
      "[[ ! -e $1/work && -d $1/staging/tree/.git ]]
printf partial > $1/staging/tree/partial
mkdir $1/unrelated
printf safe > $1/unrelated/keep",
      [root("a")],
    )
  assert invoke(dir, "a", base, run) == "returned"
  let assert Ok(_) =
    shell(
      dir,
      "[[ ! -e $1/staging && ! -e $1/work/partial && $(cat $1/unrelated/keep) == safe && $(cat $1/work/same) == original ]]",
      [root("a")],
    )
  Nil
}

pub fn a_foreign_stage_and_linked_source_are_not_used_or_cleaned_test() -> Nil {
  use dir, base <- fixture
  let assert Ok(_) =
    shell(dir, "mkdir -p $1/staging/tree; printf mine > $1/staging/tree/keep", [
      root("a"),
    ])
  assert invoke(dir, "a", base, run) == "errored"
  let assert Ok(_) =
    shell(
      dir,
      "[[ $(cat $1/staging/tree/keep) == mine ]]; mv project repo; ln -s repo project",
      [root("a")],
    )
  assert invoke(dir, "b", base, run) == "errored"
}

pub fn retries_reject_another_base_owner_and_redirected_metadata_test() -> Nil {
  use dir, base <- fixture
  let assert Ok(newer) = shell(dir, "git -C project rev-parse HEAD", [])
  assert invoke(dir, "b", base, run) == "returned"
  assert invoke(dir, "b", string.trim(newer), run) == "errored"
  let script =
    "w=$2/work g=$w/.git
refuse() { if bash -c \"$cmd\"; then exit 1; fi; }
cmd=$1
printf keep > $w/same
mv $w original; ln -s $PWD/original $w; refuse; unlink $w; mv original $w
mv $g saved; ln -s $PWD/saved $g; refuse; unlink $g
printf 'gitdir: %s/saved\\n' $PWD > $g; refuse; rm $g; mv saved $g
mv $g/kumonren-task marker; printf foreign > $g/kumonren-task; refuse
mv marker $g/kumonren-task
git -C $w switch -qc other; refuse; git -C $w switch -q -
ln $g/index linked; refuse; unlink linked
ln -s $PWD/project/same $w/link; refuse; unlink $w/link
printf '%s\\n' $PWD/project/.git > $g/commondir; refuse; rm $g/commondir
printf '%s\\n' $PWD/project/.git/objects > $g/objects/info/alternates; refuse; rm $g/objects/info/alternates
git -C $w config core.worktree $PWD/project; refuse; git config --file $g/config --unset core.worktree
[[ $(cat $w/same) == keep && $(cat project/same) == dirty ]]
bash -c \"$cmd\""
  assert invoke(dir, "b", base, script) == "returned"
}
