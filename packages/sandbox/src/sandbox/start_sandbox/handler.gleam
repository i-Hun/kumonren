//// Slice: make the sandbox of one agent run, whatever state it is in, with the
//// hosts that are allowed now. A lost sandbox comes back here, without a
//// person.

import gleam/result
import sandbox/domain.{type Allowed, type Name}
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
  allowed: Allowed,
  looks looks: Int,
) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  driver.need(name)
  advance(driver, name, allowed, looks)
}

fn advance(
  driver: Driver,
  name: Name,
  allowed: Allowed,
  looks: Int,
) -> Result(Nil, Refusal) {
  use state <- result.try(driver.state(name) |> result.map_error(Driver))
  let done = fn(change) { result.replace(change, False) }
  let ready = case state {
    domain.Running -> driver.refresh(name, allowed)
    domain.Changing -> Ok(False)
    domain.Absent -> driver.create(name, allowed) |> done
    domain.Stopped -> driver.start(name) |> done
    domain.Broken -> driver.stop(name) |> done
  }
  use ready <- result.try(case ready {
    // Someone else changed it after the look, so this change no longer fits.
    Error(ports.NotRunning) -> Ok(False)
    Ok(_) | Error(ports.Unavailable(_)) | Error(ports.Refused(_)) ->
      ready |> result.map_error(Driver)
  })
  case ready {
    True -> Ok(Nil)
    False if looks <= 1 -> Error(NotReady)
    False -> {
      driver.wait()
      advance(driver, name, allowed, looks - 1)
    }
  }
}
