import sandbox/domain
import sandbox/ports
import sandbox/stop_sandbox/handler
import sandbox/support

pub fn stop_may_be_repeated_test() -> Nil {
  let world = support.world(domain.Running)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert support.calls(world) == ["stop"]
}

pub fn nothing_to_stop_is_fine_test() -> Nil {
  let world = support.world(domain.Absent)
  assert handler.handle(world.driver, "a-1") == Ok(Nil)
  assert support.calls(world) == []
}

pub fn refusals_stay_typed_test() -> Nil {
  assert handler.handle(support.world(domain.Running).driver, "a/b")
    == Error(handler.InvalidName)
  assert handler.handle(support.failing(ports.Unavailable("lost")), "a")
    == Error(handler.Driver(ports.Unavailable("lost")))
}
