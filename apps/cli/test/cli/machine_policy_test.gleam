import cli/machine_policy as policy
import cli/workspace_test
import gleam/list
import simplifile as fs

pub fn only_a_listed_command_may_run_without_a_question_test() -> Nil {
  let text =
    "# rm -rf /\n\n  git status\ngit log *\ngit diff --stat *\nls *.txt\n"
  let allowed = [
    "git status", "git log", "git log main..dev docs/a-b", "git diff --stat",
    "git diff --stat main",
  ]
  list.each(allowed, fn(command) {
    assert policy.allows(text, command)
  })
  list.each(
    [
      "", "#", "# rm -rf /", "git", "git status -s", "git status\n", "git logs",
      "git log; rm x", "git log | sh", "git log && rm x", "git log $(rm x)",
      "git log `rm x`", "git log > x", "git log\nrm x", "git log -5\nrm x",
      "git log 'a'", "git log \\x", "ls a.txt", "sudo git status",
      // An option can write files or start a program, so a line has to name it.
      "git log -5", "git log main --output=x", "git log  --output=x",
      "git diff --stat --output=x", "git diff --stat main -- a", "git diff main",
    ],
    fn(command) {
      assert !policy.allows(text, command)
    },
  )
  assert policy.allows("*", "rm x; ls | sh")
  assert !policy.allows("", "ls")
  assert policy.allows(policy.first, "anything; at all")
}

pub fn the_first_policy_file_decides_and_a_broken_one_asks_test() -> Nil {
  use root <- workspace_test.project
  let shared = root <> "/shared"
  let own = root <> "/own"
  let paths = [shared, own]
  // Without a policy the hub decides alone.
  assert !policy.asks(paths, "ls")
  let assert Ok(Nil) = fs.write(own, "ls\n")
  assert !policy.asks(paths, "ls")
  assert policy.asks(paths, "pwd")
  // The account cannot loosen what the owner of the machine set.
  let assert Ok(Nil) = fs.write(shared, "pwd\n")
  assert policy.asks(paths, "ls")
  assert !policy.asks(paths, "pwd")
  let assert Ok(Nil) = fs.write_bits(shared, <<255>>)
  assert policy.asks(paths, "pwd")
}
