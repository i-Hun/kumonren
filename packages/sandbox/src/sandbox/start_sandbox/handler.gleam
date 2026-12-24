//// Slice: make the sandbox of one agent run, whatever state it is in, with the
//// hosts that are allowed now. A lost sandbox comes back here, without a
//// person.

import gleam/option.{None}
import gleam/result
import sandbox/catalog.{type Asked, type Misfit, Asked}
import sandbox/domain.{type Allowed, type Name}
import sandbox/ports.{type Driver, type DriverError}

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
      catalog.fits(made, asked) |> result.map_error(Misfit)
    }
  })
  let done = fn(change) { result.replace(change, False) }
  let ready = case state {
    domain.Running -> driver.refresh(name, allowed)
    domain.Changing -> Ok(False)
    domain.Absent -> driver.create(name, allowed, asked) |> done
    domain.Stopped -> driver.start(name, asked) |> done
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
      advance(driver, name, allowed, asked, looks - 1)
    }
  }
}
