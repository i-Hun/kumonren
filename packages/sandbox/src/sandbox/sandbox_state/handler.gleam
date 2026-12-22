//// Slice: tell in what state the sandbox of one agent is.

import gleam/result
import sandbox/domain.{type State}
import sandbox/ports.{type Driver, type DriverError}

pub type Refusal {
  InvalidName
  Driver(DriverError)
}

pub fn handle(driver: Driver, name: String) -> Result(State, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  driver.state(name) |> result.map_error(Driver)
}
