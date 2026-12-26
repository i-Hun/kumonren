import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import sandbox/domain.{type State}
import sandbox/ports
import sandbox/start_sandbox/handler
import sandbox/support

fn start_from(state: State) -> List(String) {
  let world = support.world(state)
  assert handler.handle(world.driver, "a-1", None, support.nothing(), looks: 9)
    == Ok(Nil)
  support.calls(world)
}

pub fn every_state_leads_to_a_running_sandbox_test() -> Nil {
  assert start_from(domain.Running) == []
  assert start_from(domain.Changing) == ["wait"]
  assert start_from(domain.Absent) == ["create", "wait"]
  assert start_from(domain.Stopped) == ["start", "wait"]
}

pub fn lost_sandbox_comes_back_without_a_person_test() -> Nil {
  assert start_from(domain.Broken) == ["stop", "wait", "start", "wait"]
}

pub fn slow_start_ends_with_a_typed_answer_test() -> Nil {
  let world = support.world(domain.Absent)
  let driver = ports.Driver(..world.driver, wait: fn() { Nil })
  assert handler.handle(driver, "a-1", None, support.nothing(), looks: 5)
    == Error(handler.NotReady)
  assert support.calls(world) == ["create"]
}

pub fn create_with_a_lost_answer_is_not_made_twice_test() -> Nil {
  let world = support.world(domain.Absent)
  let create = fn(name, allowed, asked) {
    let _ = world.driver.create(name, allowed, asked)
    Error(ports.Unavailable("lost"))
  }
  let driver = ports.Driver(..world.driver, create:)
  assert handler.handle(driver, "a-1", None, support.nothing(), looks: 9)
    == Error(handler.Driver(ports.Unavailable("lost")))
  assert handler.handle(driver, "a-1", None, support.nothing(), looks: 9)
    == Ok(Nil)
  assert support.calls(world) == ["create", "wait"]
}

pub fn change_by_another_caller_is_not_a_failure_test() -> Nil {
  let world = support.world(domain.Stopped)
  // Another caller started it after the look, so this start no longer fits.
  let start = fn(name, asked) {
    let _ = world.driver.start(name, asked)
    Error(ports.NotRunning)
  }
  let driver = ports.Driver(..world.driver, start:)
  assert handler.handle(driver, "a-1", None, support.nothing(), looks: 9)
    == Ok(Nil)
  assert support.calls(world) == ["start", "wait"]
}

pub fn start_waits_until_the_hosts_of_today_hold_test() -> Nil {
  let world = support.world(domain.Running)
  let answers = process.new_subject()
  list.each(
    [Ok(ports.HostsPending), Ok(ports.HostsPending), Ok(ports.HostsInForce)],
    process.send(answers, _),
  )
  let refresh = fn(_, _) {
    let assert Ok(answer) = process.receive(answers, 0)
    answer
  }
  let driver = ports.Driver(..world.driver, refresh:)
  assert handler.handle(driver, "a-1", None, support.nothing(), looks: 9)
    == Ok(Nil)
  assert support.calls(world) == ["wait", "wait"]
}

pub fn a_sandbox_with_old_hosts_is_not_ready_test() -> Nil {
  let world = support.world(domain.Running)
  let old =
    ports.Driver(..world.driver, refresh: fn(_, _) { Ok(ports.HostsPending) })
  assert handler.handle(old, "a-1", None, support.nothing(), looks: 5)
    == Error(handler.NotReady)
  let lost = Error(ports.Unavailable("lost"))
  let silent = ports.Driver(..world.driver, refresh: fn(_, _) { lost })
  assert handler.handle(silent, "a-1", None, support.nothing(), looks: 5)
    == Error(handler.Driver(ports.Unavailable("lost")))
}

pub fn name_cannot_reach_another_container_test() -> Nil {
  let refused = fn(name) {
    handler.handle(
      support.world(domain.Absent).driver,
      name,
      None,
      support.nothing(),
      looks: 9,
    )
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

pub fn driver_error_stays_typed_test() -> Nil {
  assert handler.handle(
      support.failing(ports.Unavailable("lost")),
      "a",
      None,
      support.nothing(),
      looks: 9,
    )
    == Error(handler.Driver(ports.Unavailable("lost")))
}

fn asked(image: String) -> domain.Asked {
  domain.Asked(Some(domain.AskedImage(image, "repository@sha256:1")), None)
}

fn made_with(image: String, state: State) -> support.World {
  let world = support.world(state)
  let made = fn(_) { Ok(Some(domain.Made(Some(image), None))) }
  support.World(..world, driver: ports.Driver(..world.driver, made:))
}

pub fn a_sandbox_of_another_image_is_refused_and_left_alone_test() -> Nil {
  use state <- list.each([domain.Running, domain.Stopped, domain.Changing])
  let world = made_with("data", state)
  assert handler.handle(world.driver, "a-1", None, asked("ops"), looks: 9)
    == Error(handler.Misfit(domain.OtherImage))
  assert support.calls(world) == []
}

pub fn a_sandbox_of_the_image_asked_for_starts_test() -> Nil {
  let world = made_with("data", domain.Stopped)
  assert handler.handle(world.driver, "a-1", None, asked("data"), looks: 9)
    == Ok(Nil)
  assert support.calls(world) == ["start", "wait"]
}

/// Another caller may have made it first, with its own image.
pub fn what_another_caller_made_in_between_is_refused_test() -> Nil {
  let world = made_with("data", domain.Absent)
  assert handler.handle(world.driver, "a-1", None, asked("ops"), looks: 9)
    == Error(handler.Misfit(domain.OtherImage))
  assert support.calls(world) == ["create", "wait"]
}
