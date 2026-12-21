//// Runs a command through `run-command.sh`, which limits its time and output.

import gleam/int
import gleam/result
import runner/command.{type Command, type Output}
import shellout

pub type Broken {
  /// The script did not work, so nobody knows whether the command ran.
  Broken(detail: String)
}

pub fn run(
  script: String,
  directory: String,
  command: Command,
) -> Result(Output, Broken) {
  let arguments = [
    int.to_string(command.seconds(command)),
    int.to_string(command.output_limit),
    command.text(command),
  ]
  // A command has no use for the token of the runner.
  let environment = shellout.SetEnvironment([#("SANDBOX_TOKEN", "")])
  case
    shellout.command(run: script, with: arguments, in: directory, opt: [
      environment,
    ])
  {
    Ok(printed) ->
      command.read(printed)
      |> result.replace_error(Broken("no result line"))
    Error(#(code, message)) ->
      Error(Broken("exit " <> int.to_string(code) <> ": " <> message))
  }
}
