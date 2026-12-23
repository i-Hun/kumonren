import sandbox/domain.{type State}
import sandbox/ports
import sandbox/start_sandbox/handler
import sandbox/support.{calls, failing, world}

fn start_from(state: State) -> List(String) {
  let world = world(state)
  assert handler.handle(world.driver, "a-1", looks: 9) == Ok(Nil)
  calls(world)
}

pub fn every_state_leads_to_a_running_sandbox_test() {
  assert start_from(domain.Running) == []
  assert start_from(domain.Changing) == ["wait"]
  assert start_from(domain.Absent) == ["create", "wait"]
  assert start_from(domain.Stopped) == ["start", "wait"]
}

pub fn lost_sandbox_comes_back_without_a_person_test() {
  assert start_from(domain.Broken) == ["stop", "wait", "start", "wait"]
}

pub fn slow_start_ends_with_a_typed_answer_test() {
  let world = world(domain.Absent)
  let driver = ports.Driver(..world.driver, wait: fn() { Nil })
  assert handler.handle(driver, "a-1", looks: 5) == Error(handler.NotReady)
  assert calls(world) == ["create"]
}

pub fn create_with_a_lost_answer_is_not_made_twice_test() {
  let world = world(domain.Absent)
  let create = fn(name) {
    let _ = world.driver.create(name)
    Error(ports.Unavailable("lost"))
  }
  let driver = ports.Driver(..world.driver, create:)
  assert handler.handle(driver, "a-1", looks: 9)
    == Error(handler.Driver(ports.Unavailable("lost")))
  assert handler.handle(driver, "a-1", looks: 9) == Ok(Nil)
  assert calls(world) == ["create", "wait"]
}

pub fn change_by_another_caller_is_not_a_failure_test() {
  let world = world(domain.Stopped)
  // Another caller started it after the look, so this start no longer fits.
  let start = fn(name) {
    let _ = world.driver.start(name)
    Error(ports.NotRunning)
  }
  let driver = ports.Driver(..world.driver, start:)
  assert handler.handle(driver, "a-1", looks: 9) == Ok(Nil)
  assert calls(world) == ["start", "wait"]
}

pub fn name_cannot_reach_another_container_test() {
  let refused = fn(name) {
    handler.handle(world(domain.Absent).driver, name, looks: 9)
    == Error(handler.InvalidName)
  }
  assert refused("")
  assert refused("../a")
  assert refused("a?force=true")
  assert refused("a/b")
  assert refused("-a")
  assert refused("A")
  assert refused("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
}

pub fn driver_error_stays_typed_test() {
  assert handler.handle(failing(ports.Unavailable("lost")), "a", looks: 9)
    == Error(handler.Driver(ports.Unavailable("lost")))
}
