//// Tools run in a real shell where some program stands for a language server.

import agent_loop
import agent_loop/ports.{ToolCall}
import agent_loop/real_shell
import agent_loop/tools
import gleam/bit_array
import gleam/json
import gleam/list
import gleam/string

/// Runs one tool in `directory`; `path` is the bash line that sets `PATH`.
pub fn tool(
  directory: String,
  path: String,
  name: String,
  arguments: List(#(String, String)),
) -> String {
  let here = real_shell.shell(".", "pwd", 10).text |> string.trim
  let path =
    string.replace(
      path,
      "$KUMONREN_LSP",
      here <> "/../../deploy/sandbox/lsp/node_modules/.bin",
    )
  let arguments =
    list.map(arguments, fn(pair) { #(pair.0, json.string(pair.1)) })
  let call = ToolCall("c1", name, json.to_string(json.object(arguments)))
  let report =
    agent_loop.run_sandbox_tool(
      fn(command, seconds) {
        Ok(real_shell.shell(directory, path <> "\n" <> command, seconds))
      },
      call,
    )
  let assert tools.Returned(_, content) = report
  content
}

const heading = "\nThis edit introduced errors:\n"

pub fn errors(report: String) -> String {
  case string.split_once(report, heading) {
    Ok(#(_, errors)) -> errors
    Error(Nil) -> ""
  }
}

/// The shell of `directory`, with `script` in the place of `server`.
pub fn stand_in(directory: String, server: String, script: String) -> String {
  let run = fn(command, seconds) {
    Ok(real_shell.shell(directory, command, seconds))
  }
  let path = "bin/" <> server
  let assert Ok(Nil) =
    agent_loop.write_sandbox_file(run, path, bit_array.from_string(script))
  let made = real_shell.shell(directory, "chmod +x " <> path, 10)
  assert made.exit_code == 0
  "PATH=\"$PWD/bin:$PATH\""
}

pub fn shell_says(directory: String, command: String) -> String {
  real_shell.shell(directory, command, 10).text |> string.trim
}
