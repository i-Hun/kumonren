//// A real shell for the tests, used through the script of the sandbox image.

import agent_loop/sandbox_tools/ports as sandbox
import gleam/int
import gleam/list
import gleam/string
import shellout

/// File names that a careless script would take for something else.
pub const hostile = [
  "plain.txt", "two words.txt", "it's \"quoted\".txt", "$(touch pwned).txt",
  "`touch pwned`.txt", "; touch pwned #.txt", "-n", "--help", "-",
  "'\u{0301};touch pwned;'\u{0301}", "'\u{200D};touch pwned;'\u{200D}",
  "-\u{0301}", "a\\b*?[x].txt", "new\nline.txt", "папка/файл.txt", "-dir/-file",
]

/// Runs the test in a new directory and removes it.
pub fn in_directory(test_body: fn(String) -> a) -> Nil {
  let assert Ok(path) =
    shellout.command(run: "mktemp", with: ["-d"], in: ".", opt: [])
  let directory = string.trim(path)
  let _ = test_body(directory)
  let assert Ok(_) =
    shellout.command(run: "rm", with: ["-rf", directory], in: ".", opt: [])
  Nil
}

/// The same script and the same reading of its last line as in the sandbox.
pub fn shell(
  directory: String,
  command: String,
  seconds: Int,
) -> sandbox.Output {
  let assert Ok(here) = shellout.command(run: "pwd", with: [], in: ".", opt: [])
  let script = string.trim(here) <> "/../../deploy/sandbox/run-command.sh"
  let assert Ok(printed) =
    shellout.command(
      run: "bash",
      with: [script, int.to_string(seconds), "200000", command],
      in: directory,
      opt: [],
    )
  let assert [last, ..lines] = string.split(printed, "\n") |> list.reverse
  let assert Ok([exit_code, timed_out, cut]) =
    string.split(last, " ") |> list.try_map(int.parse)
  sandbox.Output(
    text: lines |> list.reverse |> string.join("\n"),
    exit_code:,
    ending: case timed_out == 1 {
      True -> sandbox.TimedOut
      False -> sandbox.Exited
    },
    extent: case cut == 1 {
      True -> sandbox.Cut
      False -> sandbox.Whole
    },
  )
}
