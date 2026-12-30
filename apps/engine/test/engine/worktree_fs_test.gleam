import agent_loop
import engine/task_checkout_git_test as git
import engine/worktree_fs
import gleam/option.{None, Some}
import gleam/string

const conversation_digest =
  "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

const root = ".kumonren/worktrees/" <> conversation_digest

fn run(dir: String) -> worktree_fs.Run {
  fn(command, _) {
    let #(code, text) = case git.shell(dir, "bash -c \"$1\"", [command]) {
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
  let assert Ok(_) = git.shell(dir, "[[ ! -e .kumonren ]]", [])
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
    git.shell(
      dir,
      "mv \"$1/selected\" saved; ln -s \"$PWD/saved\" \"$1/selected\"",
      [root],
    )
  assert worktree_fs.inspect(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  assert worktree_fs.off(run, conversation_digest)
    == Error(worktree_fs.UnsafeCheckout)
  let assert Ok(_) =
    git.shell(
      dir,
      "unlink \"$1/selected\"; mv saved \"$1/selected\"; printf '\\0' >> \"$1/selected\"",
      [root],
    )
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
  let assert Ok(_) = git.shell(dir, "ln -s nowhere \"$1/selected\"", [root])
  let assert Error(_) = git.shell(dir, command, [])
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
