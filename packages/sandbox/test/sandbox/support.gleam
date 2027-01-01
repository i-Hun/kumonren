//// A driver that keeps the state of one sandbox in the mailbox of the test.

import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None, Some}
import sandbox/domain.{type State, Asked}
import sandbox/ports.{type Driver, type DriverError, Driver}

pub type World {
  World(state: Subject(State), calls: Subject(String), driver: Driver)
}

pub fn world(state: State) -> World {
  let states = process.new_subject()
  let calls = process.new_subject()
  process.send(states, state)
  let look = fn() {
    let assert Ok(state) = process.receive(states, 0)
    process.send(states, state)
    state
  }
  let change = fn(call, next) {
    fn(_) {
      process.send(calls, call)
      let _ = process.receive(states, 0)
      process.send(states, next)
      Ok(Nil)
    }
  }
  let create = change("create", domain.Changing)
  let driver =
    Driver(
      state: fn(_) { Ok(look()) },
      awake: fn() { Ok([]) },
      need: fn(_) { Nil },
      create: fn(name, _, _) { create(name) },
      start: fn(name, _) { change("start", domain.Changing)(name) },
      stop: change("stop", domain.Stopped),
      remove: change("remove", domain.Absent),
      run: fn(_, command) {
        Ok(domain.Output(domain.text(command), 0, domain.Exited, domain.Whole))
      },
      refresh: fn(_, _) { Ok(ports.HostsInForce) },
      at: fn(_) { Ok(None) },
      recorded: fn() { Ok([]) },
      decisions: fn(_, _) { Ok([]) },
      diagnose: fn(_) { Ok(domain.Look(look(), domain.NotRecorded)) },
      made: fn(_) { Ok(None) },
      wait: fn() {
        process.send(calls, "wait")
        case look() {
          domain.Changing -> {
            let _ = process.receive(states, 0)
            process.send(states, domain.Running)
          }
          domain.Absent | domain.Running | domain.Stopped | domain.Broken -> Nil
        }
      },
    )
  World(states, calls, driver)
}

pub fn calls(world: World) -> List(String) {
  case next(world.calls) {
    None -> []
    Some(call) -> [call, ..calls(world)]
  }
}

fn next(subject: Subject(String)) -> Option(String) {
  case process.receive(subject, 0) {
    Ok(call) -> Some(call)
    Error(Nil) -> None
  }
}

pub fn failing(error: DriverError) -> Driver {
  Driver(
    state: fn(_) { Error(error) },
    awake: fn() { Error(error) },
    need: fn(_) { Nil },
    create: fn(_, _, _) { Error(error) },
    start: fn(_, _) { Error(error) },
    stop: fn(_) { Error(error) },
    remove: fn(_) { Error(error) },
    run: fn(_, _) { Error(error) },
    refresh: fn(_, _) { Error(error) },
    at: fn(_) { Error(error) },
    recorded: fn() { Error(error) },
    decisions: fn(_, _) { Error(error) },
    diagnose: fn(_) { Error(error) },
    made: fn(_) { Error(error) },
    wait: fn() { Nil },
  )
}

/// An operation that names no image and no size.
pub fn nothing() -> domain.Asked {
  Asked(None, None)
}
