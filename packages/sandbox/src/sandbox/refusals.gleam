//// Each slice has refusals of its own. Here they become the few that every
//// caller of the module can meet, so the public file translates them once.

import gleam/bool
import gleam/option.{None}
import gleam/result
import sandbox/allow_hosts/handler as allow_hosts
import sandbox/domain.{type Asked, type Misfit, Asked}
import sandbox/ports.{type Driver, type DriverError}
import sandbox/remove_sandbox/handler as remove_sandbox
import sandbox/run_command/handler as run_command
import sandbox/sandbox_state/handler as sandbox_state
import sandbox/start_sandbox/handler as start_sandbox
import sandbox/stop_sandbox/handler as stop_sandbox

pub type Refused {
  BadName
  BadCommand
  StillChanging
  Mismatch(Misfit)
  Broke(DriverError)
}

pub fn start(refusal: start_sandbox.Refusal) -> Refused {
  case refusal {
    start_sandbox.InvalidName -> BadName
    start_sandbox.NotReady -> StillChanging
    start_sandbox.Misfit(misfit) -> Mismatch(misfit)
    start_sandbox.Driver(error) -> Broke(error)
  }
}

pub fn allow(refusal: allow_hosts.Refusal) -> Refused {
  case refusal {
    allow_hosts.InvalidName -> BadName
    allow_hosts.NotReady -> StillChanging
    allow_hosts.Driver(error) -> Broke(error)
  }
}

pub fn stop(refusal: stop_sandbox.Refusal) -> Refused {
  case refusal {
    stop_sandbox.InvalidName -> BadName
    stop_sandbox.Driver(error) -> Broke(error)
  }
}

pub fn remove(refusal: remove_sandbox.Refusal) -> Refused {
  case refusal {
    remove_sandbox.InvalidName -> BadName
    remove_sandbox.Driver(error) -> Broke(error)
  }
}

pub fn state(refusal: sandbox_state.Refusal) -> Refused {
  case refusal {
    sandbox_state.InvalidName -> BadName
    sandbox_state.Driver(error) -> Broke(error)
  }
}

pub fn run(refusal: run_command.Refusal) -> Refused {
  case refusal {
    run_command.InvalidName -> BadName
    run_command.InvalidCommand(_) -> BadCommand
    run_command.Driver(error) -> Broke(error)
  }
}

/// Whether the sandbox that there is has what is asked for. Nothing is looked
/// up when nothing is asked for.
pub fn fits(
  driver: Driver,
  name: String,
  asked: Asked,
) -> Result(Nil, Refused) {
  use <- bool.guard(asked == Asked(None, None), Ok(Nil))
  use name <- result.try(domain.name(name) |> result.replace_error(BadName))
  use made <- result.try(driver.made(name) |> result.map_error(Broke))
  domain.fits(made, asked) |> result.map_error(Mismatch)
}
