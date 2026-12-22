import sandbox/domain
import sandbox/ports
import sandbox/stop_sandbox/handler
import sandbox/support.{calls, failing, world}

pub fn stop_may_be_repeated_test() {
  let world = world(domain.Running)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert calls(world) == ["stop"]
}

pub fn nothing_to_stop_is_fine_test() {
  let world = world(domain.Absent)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert calls(world) == []
}

pub fn refusals_stay_typed_test() {
  assert handler.handle(world(domain.Running).driver, "a/b")
    == Error(handler.InvalidName)
  assert handler.handle(failing(ports.Unavailable("lost")), "a")
    == Error(handler.Driver(ports.Unavailable("lost")))
}
