import gleam/option.{None, Some}
import sandbox/allow_hosts/handler
import sandbox/domain
import sandbox/ports
import sandbox/support

pub fn waits_until_the_new_list_holds_test() -> Nil {
  let world = support.world(domain.Running)
  let asked = Some(["pypi.org"])
  let refresh = fn(_, allowed) {
    case allowed == asked {
      True -> Ok(ports.HostsPending)
      False -> Ok(ports.HostsInForce)
    }
  }
  let driver = ports.Driver(..world.driver, refresh:)
  assert handler.handle(driver, "a-1", None, looks: 3) == Ok(Nil)
  assert handler.handle(driver, "a-1", asked, looks: 3)
    == Error(handler.NotReady)
  assert support.calls(world) == ["wait", "wait"]
}

pub fn a_sandbox_that_does_not_run_gets_no_command_test() -> Nil {
  let world = support.world(domain.Stopped)
  assert handler.handle(world.driver, "a-1", None, looks: 3)
    == Error(handler.Driver(ports.NotRunning))
}

pub fn a_refusal_of_the_new_list_stops_the_operation_test() -> Nil {
  let refused = ports.Refused("no")
  assert handler.handle(support.failing(refused), "a-1", None, looks: 3)
    == Error(handler.Driver(refused))
}

pub fn an_invalid_name_is_refused_test() -> Nil {
  let driver = support.failing(ports.NotRunning)
  assert handler.handle(driver, "../x", None, looks: 3)
    == Error(handler.InvalidName)
}
