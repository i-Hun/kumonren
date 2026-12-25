//// The command-line client for people and scripts (ADR-0089).

import argv
import cli/command
import cli/exit
import cli/help
import cli/run
import ffi
import gleam/io
import gleam/string

pub fn main() -> Nil {
  let code = case command.parse(argv.load().arguments) {
    Ok(command) -> run.run(command)
    Error(misuse) -> {
      io.println_error("Wrong usage: " <> string.inspect(misuse))
      io.println_error(help.text)
      exit.Usage
    }
  }
  ffi.halt(exit.number(code))
}
