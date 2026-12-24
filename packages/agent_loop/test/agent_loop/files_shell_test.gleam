//// Whole files into a sandbox and out of it, on a real shell. Needs bash and
//// coreutils, as the image of the sandbox has them.

import agent_loop
import agent_loop/real_shell
import agent_loop/sandbox_tools/files
import agent_loop/sandbox_tools/ports.{type Failure, type Output}
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/string

fn shell(directory: String) -> fn(String, Int) -> Result(Output, Failure) {
  fn(command, seconds) { Ok(real_shell.shell(directory, command, seconds)) }
}

/// What another program finds in the file.
fn digest(directory: String, path: String) -> String {
  let output = real_shell.shell(directory, "sha256sum < '" <> path <> "'", 60)
  assert output.exit_code == 0
  string.slice(output.text, 0, 64)
}

pub fn every_size_goes_in_and_comes_back_test() -> Nil {
  use directory <- real_shell.in_directory
  let part = files.write_bytes
  use size <- list.each([0, 1, part - 1, part, part + 1, 3 * part + 5])
  let content = crypto.strong_random_bytes(size)
  assert agent_loop.write_sandbox_file(shell(directory), "new/a", content)
    == Ok(Nil)
  let expected =
    crypto.hash(crypto.Sha256, content)
    |> bit_array.base16_encode
    |> string.lowercase
  assert digest(directory, "new/a") == expected
  assert agent_loop.read_sandbox_file(shell(directory), "new/a", 1_000_000)
    == Ok(content)
}

pub fn a_shorter_content_leaves_nothing_of_the_old_test() -> Nil {
  use directory <- real_shell.in_directory
  let write = agent_loop.write_sandbox_file(shell(directory), "a", _)
  assert write(crypto.strong_random_bytes(files.write_bytes * 2)) == Ok(Nil)
  assert write(<<"short":utf8>>) == Ok(Nil)
  assert agent_loop.read_sandbox_file(shell(directory), "a", 5)
    == Ok(<<"short":utf8>>)
}

pub fn hostile_names_are_only_names_test() -> Nil {
  use directory <- real_shell.in_directory
  list.each(real_shell.hostile, fn(path) {
    assert agent_loop.write_sandbox_file(shell(directory), path, <<path:utf8>>)
      == Ok(Nil)
    assert agent_loop.read_sandbox_file(shell(directory), path, 1000)
      == Ok(<<path:utf8>>)
  })
  let names = real_shell.shell(directory, "ls | grep -cx pwned || true", 60)
  assert string.trim(names.text) == "0"
}

pub fn what_cannot_be_read_or_written_is_told_test() -> Nil {
  use directory <- real_shell.in_directory
  let made = real_shell.shell(directory, "mkdir d; echo 12345 > file", 60)
  assert made.exit_code == 0
  let assert Error(large) =
    agent_loop.read_sandbox_file(shell(directory), "file", 5)
  assert string.contains(large, "file has 6 bytes, the limit is 5")
  let assert Error(missing) =
    agent_loop.read_sandbox_file(shell(directory), "missing", 5)
  assert string.contains(missing, "missing or not a regular file")
  use path <- list.each(["d", "file/below"])
  let assert Error(message) =
    agent_loop.write_sandbox_file(shell(directory), path, <<"a":utf8>>)
  assert string.contains(message, "[exit code 1]")
}
