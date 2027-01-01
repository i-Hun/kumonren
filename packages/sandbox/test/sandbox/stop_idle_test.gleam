//// A driver whose sandbox always runs, and whose stop waits for the test. So the
//// test decides what happens during a stop.

import gleam/option.{None}

import gleam/erlang/process.{type Subject}
import gleam/result
import sandbox/domain.{type Name}
import sandbox/ports.{type Driver, Driver}
import sandbox/start_sandbox/handler as start_sandbox
import sandbox/stop_idle/handler
import sandbox/stop_idle/watch
import sandbox/support

type Stop =
  Subject(Result(Nil, ports.DriverError))

type World {
  World(
    driver: Driver,
    stops: Subject(Stop),
    commands: Subject(String),
    reports: Subject(watch.Report),
    retire: fn() -> Nil,
  )
}

fn name() -> Name {
  let assert Ok(name) = domain.name("a-1")
  name
}

/// The driver takes the seconds for milliseconds.
fn command(text: String, ms ms: Int) -> domain.Command {
  let assert Ok(command) = domain.command(text:, seconds: ms)
  command
}

fn done() -> Result(domain.Output, ports.DriverError) {
  Ok(domain.Output("", 0, domain.Exited, domain.Whole))
}

fn lost() -> Result(a, ports.DriverError) {
  Error(ports.Unavailable("lost"))
}

/// One command has just ended, and the next look comes every 5 ms.
fn world(idle_ms idle_ms: Int) -> World {
  let stops = process.new_subject()
  let commands = process.new_subject()
  let reports = process.new_subject()
  let driver =
    Driver(
      ..support.failing(ports.Refused("not in this test")),
      state: fn(_) { Ok(domain.Running) },
      awake: fn() { Ok([name()]) },
      start: fn(_, _) { Ok(Nil) },
      stop: fn(_) {
        let stop = process.new_subject()
        process.send(stops, stop)
        process.receive(stop, 2000) |> result.unwrap(lost())
      },
      run: fn(_, command) {
        process.send(commands, domain.text(command))
        process.sleep(domain.seconds(command))
        case domain.text(command) {
          "lost" -> lost()
          _ -> done()
        }
      },
      refresh: fn(_, _) { Ok(ports.HostsInForce) },
      wait: fn() { process.sleep(5) },
    )
  let counter = watch.new()
  let assert Ok(_) =
    watch.start(counter, driver, idle_ms:, every_ms: 5, report: fn(report) {
      process.send(reports, report)
    })
  let driver = watch.counted(counter, driver)
  // Without a start a command of an earlier launcher might still run, and
  // without a command the start might go on.
  let assert Ok(Nil) = driver.start(name(), support.nothing())
  assert driver.run(name(), command("first", ms: 1)) == done()
  assert process.receive(commands, 0) == Ok("first")
  World(driver:, stops:, commands:, reports:, retire: fn() {
    watch.retire(counter)
  })
}

/// What the next stop came to. A look without one is told as an empty list.
fn told(world: World) -> watch.Report {
  let assert Ok(report) = process.receive(world.reports, 1000)
  case report {
    Ok([]) -> told(world)
    _ -> report
  }
}

pub fn an_idle_sandbox_stops_after_its_last_command_test() -> Nil {
  let world = world(idle_ms: 100)
  assert process.receive(world.stops, 50) == Error(Nil)
  let assert Ok(stop) = process.receive(world.stops, 1000)
  process.send(stop, Ok(Nil))
  assert told(world) == Ok([#(name(), Ok(Nil))])
}

pub fn a_command_longer_than_the_limit_is_not_interrupted_test() -> Nil {
  let world = world(idle_ms: 100)
  let ended = process.new_subject()
  process.spawn(fn() {
    process.send(ended, world.driver.run(name(), command("long", ms: 400)))
  })
  assert process.receive(world.stops, 300) == Error(Nil)
  assert process.receive(world.commands, 0) == Ok("long")
  assert process.receive(ended, 1000) == Ok(done())
  let assert Ok(_) = process.receive(world.stops, 1000)
  Nil
}

pub fn a_command_with_an_unknown_outcome_may_still_run_test() -> Nil {
  let world = world(idle_ms: 100)
  assert world.driver.run(name(), command("lost", ms: 1)) == lost()
  assert process.receive(world.stops, 300) == Error(Nil)
}

pub fn a_command_during_a_stop_does_not_reach_the_sandbox_test() -> Nil {
  let world = world(idle_ms: 10)
  // The driver was asked to stop and has not answered yet.
  let assert Ok(stop) = process.receive(world.stops, 1000)
  assert world.driver.run(name(), command("late", ms: 1))
    == Error(ports.NotRunning)
  assert process.receive(world.commands, 0) == Error(Nil)
  process.send(stop, Ok(Nil))
}

pub fn a_start_waits_for_the_end_of_a_stop_test() -> Nil {
  let world = world(idle_ms: 200)
  let assert Ok(stop) = process.receive(world.stops, 1000)
  let started = process.new_subject()
  process.spawn(fn() {
    let outcome =
      start_sandbox.handle(
        world.driver,
        "a-1",
        None,
        support.nothing(),
        looks: 1000,
      )
    process.send(started, outcome)
  })
  assert process.receive(started, 50) == Error(Nil)
  process.send(stop, Ok(Nil))
  assert process.receive(started, 1000) == Ok(Ok(Nil))
}

pub fn a_failed_stop_is_told_and_tried_again_test() -> Nil {
  let world = world(idle_ms: 10)
  let assert Ok(stop) = process.receive(world.stops, 1000)
  process.send(stop, lost())
  assert told(world) == Ok([#(name(), lost())])
  let assert Ok(stop) = process.receive(world.stops, 1000)
  process.send(stop, Ok(Nil))
  assert told(world) == Ok([#(name(), Ok(Nil))])
}

pub fn without_the_list_nothing_is_stopped_test() -> Nil {
  let door =
    handler.Door(claim: fn(_) { handler.Claimed }, release: fn() { Nil })
  assert handler.handle(support.failing(ports.Unavailable("lost")), door)
    == Error(ports.Unavailable("lost"))
}

pub fn a_sandbox_that_stopped_meanwhile_is_not_a_failure_test() -> Nil {
  let door =
    handler.Door(claim: fn(_) { handler.Claimed }, release: fn() { Nil })
  let driver =
    Driver(..support.failing(ports.NotRunning), awake: fn() { Ok([name()]) })
  assert handler.handle(driver, door) == Ok([#(name(), Ok(Nil))])
}

/// Another launcher may use the sandbox then, and its commands are not counted
/// here.
pub fn a_retired_watch_stops_nothing_and_still_runs_commands_test() -> Nil {
  let world = world(idle_ms: 50)
  world.retire()
  assert process.receive(world.stops, 300) == Error(Nil)
  assert world.driver.run(name(), command("late", ms: 1)) == done()
}

/// Else the stop could hit what the next launcher starts.
pub fn retiring_waits_for_a_stop_under_way_test() -> Nil {
  let world = world(idle_ms: 10)
  let assert Ok(stop) = process.receive(world.stops, 1000)
  let retired = process.new_subject()
  process.spawn(fn() { process.send(retired, world.retire()) })
  assert process.receive(retired, 200) == Error(Nil)
  process.send(stop, lost())
  assert process.receive(retired, 1000) == Ok(Nil)
  // The failed stop is not tried again.
  assert process.receive(world.stops, 200) == Error(Nil)
}
