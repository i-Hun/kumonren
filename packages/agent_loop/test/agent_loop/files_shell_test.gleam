//// Whole files into a sandbox and out of it, on a real shell. Needs bash and
//// coreutils, as the image of the sandbox has them.

import agent_loop
import agent_loop/real_shell
import agent_loop/sandbox_tools/files
import agent_loop/sandbox_tools/ports.{type Failure, type Output}
import agent_loop/tools
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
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
  assert string.contains(
    files.problem_to_string(large),
    "file has 6 bytes, the limit is 5",
  )
  let assert Error(missing) =
    agent_loop.read_sandbox_file(shell(directory), "missing", 5)
  assert string.contains(
    files.problem_to_string(missing),
    "missing or not a regular file",
  )
  let write = fn(path, content) {
    agent_loop.write_sandbox_file(shell(directory), path, content)
  }
  // Nothing else than a file is written to: a pipe would wait for a reader.
  use path <- list.each(["d", "/dev/null"])
  let refused = write(path, <<"a":utf8>>)
  assert refused == Error(files.NoFile(path:))
  let assert Error(message) = write("file/below", <<"a":utf8>>)
  assert string.contains(files.problem_to_string(message), "[exit code 1]")
  assert write("file", <<1:size(3)>>)
    == Error(files.NotWholeBytes(path: "file"))
}

/// A sandbox that starts anew in the middle has an empty `/tmp`.
pub fn a_part_that_is_lost_leaves_the_old_file_test() -> Nil {
  use directory <- real_shell.in_directory
  let commands = process.new_subject()
  let run = fn(command, seconds) {
    let is_second = process.receive(commands, 0) == Ok(Nil)
    process.send(commands, Nil)
    let assert Ok(#(arguments, script)) = string.split_once(command, "\n")
    let lose = case is_second {
      True -> "\nrm \"$2\"\n"
      False -> "\n"
    }
    Ok(real_shell.shell(directory, arguments <> lose <> script, seconds))
  }
  let write = fn(run, content) {
    agent_loop.write_sandbox_file(run, "a", content)
  }
  assert write(shell(directory), <<"old":utf8>>) == Ok(Nil)
  let content = crypto.strong_random_bytes(files.write_bytes * 2)
  let assert Error(message) = write(run, content)
  assert string.contains(
    files.problem_to_string(message),
    "parts of the content are missing",
  )
  assert agent_loop.read_sandbox_file(shell(directory), "a", 5)
    == Ok(<<"old":utf8>>)
  assert write(shell(directory), content) == Ok(Nil)
}

pub fn a_part_that_comes_twice_changes_nothing_test() -> Nil {
  use directory <- real_shell.in_directory
  let run = fn(command, seconds) {
    let _ = real_shell.shell(directory, command, seconds)
    Ok(real_shell.shell(directory, command, seconds))
  }
  let content = crypto.strong_random_bytes(files.write_bytes * 2)
  let assert Ok(first) = bit_array.slice(content, 0, files.write_bytes * 2 - 1)
  assert agent_loop.write_sandbox_file(shell(directory), "a", first) == Ok(Nil)
  // The last command finds only its own part the second time.
  let assert Error(_) = agent_loop.write_sandbox_file(run, "a", content)
  assert agent_loop.read_sandbox_file(shell(directory), "a", 1_000_000)
    == Ok(content)
}

fn received(subject: process.Subject(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(item) -> [item, ..received(subject)]
    Error(Nil) -> []
  }
}

pub fn a_part_that_comes_late_changes_nothing_test() -> Nil {
  use directory <- real_shell.in_directory
  let commands = process.new_subject()
  let run = fn(command, seconds) {
    let earlier = received(commands)
    list.append(earlier, [command]) |> list.each(process.send(commands, _))
    // The first part once more, after the second one.
    let late = case earlier {
      [first, _] -> [first]
      _ -> []
    }
    list.each(late, real_shell.shell(directory, _, seconds))
    Ok(real_shell.shell(directory, command, seconds))
  }
  let content = crypto.strong_random_bytes(files.write_bytes * 3)
  assert agent_loop.write_sandbox_file(run, "a", content) == Ok(Nil)
  assert agent_loop.read_sandbox_file(shell(directory), "a", 1_000_000)
    == Ok(content)
}

pub fn nothing_follows_a_part_without_an_answer_test() -> Nil {
  let commands = process.new_subject()
  let run = fn(_, _) {
    process.send(commands, Nil)
    Error(ports.Unavailable)
  }
  let content = crypto.strong_random_bytes(files.write_bytes * 2)
  // By this very text the turn knows that a command may still run.
  assert agent_loop.write_sandbox_file(run, "a", content)
    == Error(files.NoOutput(ports.Unavailable))
  assert files.problem_to_string(files.NoOutput(ports.Unavailable))
    == tools.sandbox_unavailable_text
  assert process.receive(commands, 0) == Ok(Nil)
  assert process.receive(commands, 0) == Error(Nil)
}
