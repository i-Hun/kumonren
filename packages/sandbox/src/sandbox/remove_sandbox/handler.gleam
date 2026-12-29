//// Slice: remove the sandbox of one agent with its disk.

import gleam/result
import sandbox/domain
import sandbox/ports.{type Driver, type DriverError}

/// Why nothing was removed, or why nobody knows.
pub type Refusal {
  InvalidName
  Driver(DriverError)
}

/// The files are gone for good. A sandbox that is not there is no error.
pub fn handle(driver: Driver, name: String) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  driver.remove(name) |> result.map_error(Driver)
}
