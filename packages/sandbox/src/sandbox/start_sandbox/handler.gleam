//// Slice: make the sandbox of one agent run, whatever state it is in. A lost
//// sandbox comes back here, without a person.

import gleam/result
import sandbox/domain.{type Name}
import sandbox/ports.{type Driver, type DriverError}

pub type Refusal {
  InvalidName
  /// It is still starting. Ask again.
  NotReady
  Driver(DriverError)
}

/// Looks at the state up to `looks` times before it gives up.
pub fn handle(
  driver: Driver,
  name: String,
  looks looks: Int,
) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  driver.need(name)
  advance(driver, name, looks)
}

fn advance(driver: Driver, name: Name, looks: Int) -> Result(Nil, Refusal) {
  use state <- result.try(driver.state(name) |> result.map_error(Driver))
  let next = case state {
    domain.Running | domain.Changing -> Ok(Nil)
    domain.Absent -> driver.create(name)
    domain.Stopped -> driver.start(name)
    domain.Broken -> driver.stop(name)
  }
  use _ <- result.try(case next {
    // Someone else changed it after the look, so this change no longer fits.
    Error(ports.NotRunning) -> Ok(Nil)
    _ -> next |> result.map_error(Driver)
  })
  case state {
    domain.Running -> Ok(Nil)
    _ if looks <= 1 -> Error(NotReady)
    _ -> {
      driver.wait()
      advance(driver, name, looks - 1)
    }
  }
}
