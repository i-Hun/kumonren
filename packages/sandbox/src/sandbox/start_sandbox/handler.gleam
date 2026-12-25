//// Slice: make the sandbox of one agent run, whatever state it is in, with the
//// hosts that the operator allows now. A lost sandbox comes back here, without a
//// person.

import gleam/result
import sandbox/domain.{type Name}
import sandbox/ports.{type Driver, type DriverError}

/// Why the sandbox does not take commands yet.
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

/// How far one look at the sandbox came.
type Progress {
  Ready
  Underway
}

fn advance(driver: Driver, name: Name, looks: Int) -> Result(Nil, Refusal) {
  use state <- result.try(driver.state(name) |> result.map_error(Driver))
  let done = fn(change) { result.replace(change, Underway) }
  let progress = case state {
    domain.Running ->
      driver.refresh(name)
      |> result.map(fn(hosts) {
        case hosts {
          ports.HostsInForce -> Ready
          ports.HostsPending -> Underway
        }
      })
    domain.Changing -> Ok(Underway)
    domain.Absent -> driver.create(name) |> done
    domain.Stopped -> driver.start(name) |> done
    domain.Broken -> driver.stop(name) |> done
  }
  use progress <- result.try(case progress {
    // Someone else changed it after the look, so this change no longer fits.
    Error(ports.NotRunning) -> Ok(Underway)
    Ok(_) | Error(ports.Unavailable(_)) | Error(ports.Refused(_)) ->
      progress |> result.map_error(Driver)
  })
  case progress {
    Ready -> Ok(Nil)
    Underway if looks <= 1 -> Error(NotReady)
    Underway -> {
      driver.wait()
      advance(driver, name, looks - 1)
    }
  }
}
