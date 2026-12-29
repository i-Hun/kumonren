import sandbox/domain
import sandbox/ports
import sandbox/remove_sandbox/handler
import sandbox/support

pub fn remove_reaches_the_driver_test() -> Nil {
  let world = support.world(domain.Stopped)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert support.calls(world) == ["remove"]
}

pub fn refusals_stay_typed_test() -> Nil {
  assert handler.handle(support.world(domain.Running).driver, "")
    == Error(handler.InvalidName)
  assert handler.handle(support.failing(ports.Unavailable("lost")), "a")
    == Error(handler.Driver(ports.Unavailable("lost")))
}
