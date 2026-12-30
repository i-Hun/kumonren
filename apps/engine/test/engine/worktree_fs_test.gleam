import agent_checkpoints
import agent_loop
import engine/task_checkout_git_test as git
import engine/worktree_fs
import gleam/option.{None, Some}
import gleam/string

const conversation_digest =
  "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

const root = ".kumonren/worktrees/" <> conversation_digest

const selector =
  agent_checkpoints.worktree_selections
  <> "/"
  <> conversation_digest
  <> "/selected"

fn run(dir: String) -> worktree_fs.Run {
  run_with(dir, git.shell)
}

fn run_with(
  dir: String,
  shell: fn(String, String, List(String)) -> Result(String, #(Int, String)),
) -> worktree_fs.Run {
  fn(command, _) {
    let #(code, text) = case shell(dir, "bash -c \"$1\"", [command]) {
      Ok(text) -> #(0, text)
      Error(problem) -> problem
    }
    Ok(agent_loop.sandbox_output(
      text:,
      exit_code: code,
      ending: agent_loop.exited,
      extent: agent_loop.whole,
    ))
  }
}

pub fn inspecting_or_disabling_an_unused_conversation_is_read_only_test() -> Nil {
  use dir, _ <- git.fixture
  let run = run(dir)
  assert worktree_fs.inspect(run, conversation_digest) == Ok(None)
  assert worktree_fs.off(run, conversation_digest) == Ok(Nil)
  let assert Ok(_) =
    git.shell(dir, "[[ ! -e .kumonren && ! -e $1 ]]", [
      agent_checkpoints.worktree_selections,
    ])
  Nil
}

pub fn a_failed_switch_preserves_the_previous_checkout_and_edits_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  let path = root <> "/" <> base <> "/work"
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  assert worktree_fs.inspect(run, conversation_digest) == Ok(Some(path))
  let assert Ok(_) = git.shell(dir, "printf edited > \"$1/same\"", [path])
  assert worktree_fs.select(run, conversation_digest, string.repeat("0", 40))
    == Error(worktree_fs.UnavailableCommit)
  assert worktree_fs.inspect(run, conversation_digest) == Ok(Some(path))
  assert worktree_fs.off(run, conversation_digest) == Ok(Nil)
  assert worktree_fs.inspect(run, conversation_digest) == Ok(None)
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  assert git.shell(dir, "cat \"$1/same\" project/same", [path])
    == Ok("editeddirty")
}

pub fn an_unsafe_selector_or_ancestor_never_looks_unselected_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  let assert Ok(_) =
    git.shell(dir, "mkdir elsewhere; ln -s elsewhere .kumonren", [])
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  let assert Ok(_) = git.shell(dir, "unlink .kumonren", [])
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  let assert Ok(_) =
    git.shell(dir, "mv \"$1\" saved; ln -s \"$PWD/saved\" \"$1\"", [selector])
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  assert worktree_fs.off(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  let assert Ok(_) =
    git.shell(dir, "unlink \"$1\"; mv saved \"$1\"; printf '\\0' >> \"$1\"", [
      selector,
    ])
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
}

pub fn deferred_home_commands_only_run_without_a_selector_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  let command =
    worktree_fs.unselected_prefix(conversation_digest) <> "printf home"
  assert git.shell(dir, command, []) == Ok("home")
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  let assert Error(_) = git.shell(dir, command, [])
  assert worktree_fs.off(run, conversation_digest) == Ok(Nil)
  assert git.shell(dir, command, []) == Ok("home")
  let assert Ok(_) =
    git.shell(dir, "rm \"$1\"; ln -s nowhere \"$1\"", [selector])
  let assert Error(_) = git.shell(dir, command, [])
  Nil
}

pub fn losing_the_selector_blocks_routing_until_explicit_off_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  let path = root <> "/" <> base <> "/work"
  let home =
    worktree_fs.unselected_prefix(conversation_digest) <> "cat project/same"
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  let assert Ok(_) =
    git.shell(dir, "printf edited > \"$1/same\"; rm -- \"$2\"", [path, selector])

  let routing = #(
    worktree_fs.inspect(run, conversation_digest),
    git.shell(dir, home, []),
  )
  let assert #(Error(worktree_fs.UnsafeCheckout), Error(#(41, _))) = routing
  assert worktree_fs.select(run, conversation_digest, string.repeat("0", 40))
    == Error(worktree_fs.UnavailableCommit)
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)

  assert worktree_fs.off(run, conversation_digest) == Ok(Nil)
  assert git.shell(dir, "cat -- \"$1\" \"$2/same\"", [selector, path])
    == Ok("off\nedited")
  assert worktree_fs.inspect(run, conversation_digest) == Ok(None)
  assert git.shell(dir, home, []) == Ok("dirty")
}

pub fn a_failed_first_switch_leaves_a_valid_off_selection_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  assert worktree_fs.select(run, conversation_digest, string.repeat("0", 40))
    == Error(worktree_fs.UnavailableCommit)
  assert git.shell(dir, "cat -- \"$1\"", [selector]) == Ok("off\n")
  assert worktree_fs.inspect(run, conversation_digest) == Ok(None)
  let home =
    worktree_fs.unselected_prefix(conversation_digest) <> "cat project/same"
  assert git.shell(dir, home, []) == Ok("dirty")
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  assert worktree_fs.inspect(run, conversation_digest)
    == Ok(Some(root <> "/" <> base <> "/work"))
}

pub fn either_key_directory_is_evidence_of_a_lost_selector_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  let home =
    worktree_fs.unselected_prefix(conversation_digest) <> "cat project/same"
  let assert Ok(_) = git.shell(dir, "mkdir -p -- \"${1%/*}\"", [selector])
  let state_only = #(
    worktree_fs.inspect(run, conversation_digest),
    git.shell(dir, home, []),
  )
  let assert Ok(_) =
    git.shell(dir, "rmdir -- \"${1%/*}\"; mkdir -p -- \"$2\"", [selector, root])
  let checkout_only = #(
    worktree_fs.inspect(run, conversation_digest),
    git.shell(dir, home, []),
  )

  let assert #(Error(worktree_fs.UnsafeCheckout), Error(#(41, _))) = state_only
  let assert #(Error(worktree_fs.UnsafeCheckout), Error(#(41, _))) =
    checkout_only
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  assert worktree_fs.inspect(run, conversation_digest)
    == Ok(Some(root <> "/" <> base <> "/work"))
}

pub fn a_missing_checkout_namespace_does_not_send_a_selected_turn_home_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  assert worktree_fs.select(run, conversation_digest, base) == Ok(Nil)
  let assert Ok(_) = git.shell(dir, "mv .kumonren offline", [])
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  let command =
    worktree_fs.unselected_prefix(conversation_digest) <> "printf home"
  let assert Error(#(41, _)) = git.shell(dir, command, [])
  assert worktree_fs.off(run, conversation_digest) == Ok(Nil)
  assert worktree_fs.inspect(run, conversation_digest) == Ok(None)
  assert git.shell(dir, command, []) == Ok("home")
}

pub fn an_unsearchable_parent_does_not_count_as_an_absent_selector_test() -> Nil {
  use dir, _ <- git.fixture
  let as_person = fn(dir, script, args) {
    git.shell(
      dir,
      "if [[ $(id -u) = 0 ]]; then
        chown -R 65534:65534 .
        exec setpriv --reuid=65534 --regid=65534 --clear-groups bash -euo pipefail -c \"$@\"
       fi
       exec bash -euo pipefail -c \"$@\"",
      [script, "test", ..args],
    )
  }
  let assert Ok(_) = as_person(dir, "mkdir -m 400 .kumonren", [])
  let inspected =
    worktree_fs.inspect(run_with(dir, as_person), conversation_digest)
  let command =
    worktree_fs.unselected_prefix(conversation_digest) <> "printf home"
  let cold = as_person(dir, command, [])
  let assert Ok(_) = as_person(dir, "chmod 700 .kumonren", [])
  assert inspected == Error(worktree_fs.UnsafeCheckout)
  let assert Error(#(41, _)) = cold
  Nil
}

pub fn an_inline_only_selection_cannot_silently_run_at_home_test() -> Nil {
  use dir, base <- git.fixture
  let run = run(dir)
  let assert Ok(_) =
    git.shell(dir, "mkdir -p \"$1\"; printf '%s\\n' \"$2\" > \"$1/selected\"", [
      root,
      base,
    ])
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  let command =
    worktree_fs.unselected_prefix(conversation_digest) <> "printf home"
  let assert Error(#(41, _)) = git.shell(dir, command, [])
  assert worktree_fs.off(run, conversation_digest) == Ok(Nil)
  assert worktree_fs.inspect(run, conversation_digest) == Ok(None)
  let assert Ok(_) = git.shell(dir, "test -f \"$1/selected\"", [root])
  Nil
}

pub fn a_turn_keeps_its_snapshot_but_refuses_a_replaced_checkout_test() -> Nil {
  use dir, first <- git.fixture
  let run = run(dir)
  assert worktree_fs.select(run, conversation_digest, first) == Ok(Nil)
  let assert Ok(Some(path)) = worktree_fs.inspect(run, conversation_digest)
  let assert Ok(newer) = git.shell(dir, "git -C project rev-parse HEAD", [])
  assert worktree_fs.select(run, conversation_digest, string.trim(newer))
    == Ok(Nil)
  let command = worktree_fs.prefix(path) <> "cat same; printf scoped > reached"
  assert git.shell(dir, command, []) == Ok("original")
  let assert Ok(_) =
    git.shell(dir, "mv \"$1\" old; ln -s \"$PWD/old\" \"$1\"; rm old/reached", [
      path,
    ])
  let assert Error(_) = git.shell(dir, command, [])
  let assert Ok(_) =
    git.shell(dir, "unlink \"$1\"; mkdir -p \"$1/.git\"", [path])
  let assert Error(_) = git.shell(dir, command, [])
  let assert Ok(_) =
    git.shell(
      dir,
      "[[ ! -e reached && ! -e old/reached && ! -e \"$1/reached\" ]]",
      [
        path,
      ],
    )
  Nil
}
