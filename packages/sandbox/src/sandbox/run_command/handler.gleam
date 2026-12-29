//// Slice: run one command of the model in the sandbox of its agent.
//// It is not repeated here: a command may have effects.

import gleam/result
import sandbox/domain.{type InvalidCommand, type Output}
import sandbox/ports.{type Driver, type DriverError}

/// Why there is no output. After an unavailable driver the command may have
/// run.
pub type Refusal {
  InvalidName
  InvalidCommand(InvalidCommand)
  Driver(DriverError)
}

/// The sandbox has to run: this never starts it.
pub fn handle(
  driver: Driver,
  name: String,
  text text: String,
  seconds seconds: Int,
) -> Result(Output, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  use command <- result.try(
    domain.command(text:, seconds:) |> result.map_error(InvalidCommand),
  )
  driver.run(name, command) |> result.map_error(Driver)
}
