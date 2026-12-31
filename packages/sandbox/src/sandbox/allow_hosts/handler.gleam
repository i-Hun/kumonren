//// Slice: give a running sandbox the hosts of its next command, and wait until
//// they hold. A sandbox that does not run gets `NotRunning`, so that no command
//// runs with a list that was never given.

import gleam/result
import sandbox/domain.{type Name}
import sandbox/host_rules.{type Allowed}
import sandbox/ports.{type Driver, type DriverError}

pub type Refusal {
  InvalidName
  /// The new list does not hold yet. Ask again.
  NotReady
  Driver(DriverError)
}

pub fn handle(
  driver: Driver,
  name: String,
  allowed: Allowed,
  looks looks: Int,
) -> Result(Nil, Refusal) {
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  use state <- result.try(driver.state(name) |> result.map_error(Driver))
  case state {
    domain.Running -> hold(driver, name, allowed, looks)
    domain.Absent | domain.Changing | domain.Stopped | domain.Broken ->
      Error(Driver(ports.NotRunning))
  }
}

fn hold(
  driver: Driver,
  name: Name,
  allowed: Allowed,
  looks: Int,
) -> Result(Nil, Refusal) {
  case driver.refresh(name, allowed) {
    Ok(ports.HostsInForce) -> Ok(Nil)
    Ok(ports.HostsPending) if looks > 1 -> {
      driver.wait()
      hold(driver, name, allowed, looks - 1)
    }
    Ok(ports.HostsPending) -> Error(NotReady)
    Error(error) -> Error(Driver(error))
  }
}
