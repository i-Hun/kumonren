import sandbox/domain
import sandbox/ports
import sandbox/sandbox_state/handler
import sandbox/support.{failing, world}

pub fn state_comes_from_the_driver_test() {
  assert handler.handle(world(domain.Broken).driver, "a-1") == Ok(domain.Broken)
}

pub fn refusals_stay_typed_test() {
  assert handler.handle(world(domain.Running).driver, "a b")
    == Error(handler.InvalidName)
  assert handler.handle(failing(ports.Unavailable("lost")), "a")
    == Error(handler.Driver(ports.Unavailable("lost")))
}
