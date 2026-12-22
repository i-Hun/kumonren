import sandbox/domain
import sandbox/ports
import sandbox/remove_sandbox/handler
import sandbox/support.{calls, failing, world}

pub fn remove_reaches_the_driver_test() {
  let world = world(domain.Stopped)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert calls(world) == ["remove"]
}

pub fn refusals_stay_typed_test() {
  assert handler.handle(world(domain.Running).driver, "")
    == Error(handler.InvalidName)
  assert handler.handle(failing(ports.Unavailable("lost")), "a")
    == Error(handler.Driver(ports.Unavailable("lost")))
}
