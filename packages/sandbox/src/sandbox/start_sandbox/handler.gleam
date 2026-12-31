//// Slice: make the sandbox of one agent run, whatever state it is in, with the
//// hosts that are allowed now. A lost sandbox comes back here, without a
//// person.

import gleam/option.{None}
import gleam/result
import sandbox/domain.{type Asked, type Misfit, type Name, Asked}
import sandbox/host_rules.{type Allowed}
import sandbox/ports.{type Driver, type DriverError}

/// Why the sandbox does not take commands yet.
pub type Refusal {
  InvalidName
  /// It is still starting. Ask again.
  NotReady
  /// The sandbox exists with another image or size than the one asked for.
  Misfit(Misfit)
  Driver(DriverError)
}

/// Looks at the state up to `looks` times before it gives up.
pub fn handle(
  driver: Driver,
  name: String,
  allowed: Allowed,
  asked: Asked,
  looks looks: Int,
) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  driver.need(name)
  advance(driver, name, allowed, asked, looks)
}

/// How far one look at the sandbox came.
type Progress {
  Ready
  Underway
}

fn advance(
  driver: Driver,
  name: Name,
  allowed: Allowed,
  asked: Asked,
  looks: Int,
) -> Result(Nil, Refusal) {
  use state <- result.try(driver.state(name) |> result.map_error(Driver))
  // At every look: another caller may have made it in between.
  let exists = case state {
    domain.Absent | domain.Broken -> False
    domain.Running | domain.Changing | domain.Stopped -> True
  }
  use _ <- result.try(case exists && asked != Asked(None, None) {
    False -> Ok(Nil)
    True -> {
      use made <- result.try(driver.made(name) |> result.map_error(Driver))
      domain.fits(made, asked) |> result.map_error(Misfit)
    }
  })
  let done = fn(change) { result.replace(change, Underway) }
  let progress = case state {
    domain.Running ->
      driver.refresh(name, allowed)
      |> result.map(fn(hosts) {
        case hosts {
          ports.HostsInForce -> Ready
          ports.HostsPending -> Underway
        }
      })
    domain.Changing -> Ok(Underway)
    domain.Absent -> driver.create(name, allowed, asked) |> done
    domain.Stopped -> driver.start(name, asked) |> done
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
      advance(driver, name, allowed, asked, looks - 1)
    }
  }
}
