//// Slice: stop the sandbox of one agent and keep its disk.
//// Fine if nothing runs.

import gleam/result
import sandbox/domain
import sandbox/ports.{type Driver, type DriverError}

pub type Refusal {
  InvalidName
  Driver(DriverError)
}

pub fn handle(driver: Driver, name: String) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  use state <- result.try(driver.state(name) |> result.map_error(Driver))
  case state {
    domain.Absent | domain.Stopped -> Ok(Nil)
    domain.Running | domain.Changing | domain.Broken ->
      driver.stop(name) |> result.map_error(Driver)
  }
}
