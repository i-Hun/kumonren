//// Slice: remove the sandbox of one agent with its disk.

import gleam/result
import sandbox/domain
import sandbox/ports.{type Driver, type DriverError}

pub type Refusal {
  InvalidName
  Driver(DriverError)
}

pub fn handle(driver: Driver, name: String) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  driver.remove(name) |> result.map_error(Driver)
}
