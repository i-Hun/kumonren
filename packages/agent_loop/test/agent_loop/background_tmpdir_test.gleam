//// Nothing that reads the output of a command leaves files in TMPDIR.

import agent_loop/ports.{ToolCall}
import agent_loop/real_shell
import agent_loop/sandbox_tools/handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/processes
import agent_loop/tools.{Returned}
import gleam/int
import gleam/json.{type Json}
import gleam/string
import shellout

pub fn a_background_process_leaves_its_tmpdir_empty_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ = real_shell.shell(directory, "mkdir tmp", 5)
  let use_tool = fn(name: String, arguments: List(#(String, Json))) {
    handler.run(
      sandbox.Sandbox(run: fn(command, seconds) {
        let command = "export TMPDIR=\"$PWD/tmp\"\n" <> command
        Ok(real_shell.shell(directory, command, seconds))
      }),
      ToolCall("c", name, json.to_string(json.object(arguments))),
    )
  }
  let length = processes.segment_bytes + 1000
  let assert Returned(_, _) =
    use_tool("bash", [
      #(
        "command",
        json.string("head -c " <> int.to_string(length) <> " /dev/zero"),
      ),
      #("background", json.bool(True)),
    ])
  let assert Returned(_, shown) =
    use_tool("process", [
      #("action", json.string("wait")),
      #("id", json.int(1)),
    ])
  assert string.contains(shown, "[process 1: ended with exit code 0]")
  let kept =
    real_shell.shell(
      directory,
      "stat -c %s .kumonren/jobs/1/prev .kumonren/jobs/1/out; ls -A tmp",
      5,
    )
  assert kept.text == int.to_string(processes.segment_bytes) <> "\n1000\n"
}

pub fn run_command_leaves_its_tmpdir_empty_test() -> Nil {
  use directory <- real_shell.in_directory
  let assert Ok(here) = shellout.command(run: "pwd", with: [], in: ".", opt: [])
  let script = string.trim(here) <> "/../../deploy/sandbox/run-command.sh"
  let _ = real_shell.shell(directory, "mkdir tmp", 5)
  let assert Ok(printed) =
    shellout.command(
      run: "env",
      with: [
        "TMPDIR=" <> directory <> "/tmp",
        "bash",
        script,
        "5",
        "200000",
        "echo hi",
      ],
      in: directory,
      opt: [],
    )
  assert printed == "hi\n\n0 0 0"
  assert real_shell.shell(directory, "ls -A tmp", 5).text == ""
}
