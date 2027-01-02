//// Only the first idle worker asks the hub. Its name stays with it even if
//// the line restarts while a claim is in flight. The other idle workers wait
//// on the line itself and rejoin when their supervisor restarts them.

import gleam/erlang/process.{type Monitor, type Name, type Pid, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision

pub type Message {
  Enter(worker: Pid, first: Subject(Nil))
  Leave
  Work
  Ended(process.Down)
  FewLeft(reply: Subject(Bool))
}

type Waiting {
  Waiting(worker: Pid, first: Subject(Nil), monitor: Monitor)
}

type Line {
  Line(
    head: Name(Nil),
    active: Option(Monitor),
    waiting: List(Waiting),
    reserve: Int,
    starting: Int,
  )
}

pub fn supervised(
  name: Name(Message),
  head: Name(Nil),
  size: Int,
) -> supervision.ChildSpecification(Nil) {
  // The supervisor runs this child specification once at startup and again
  // on each restart. Only at startup do we know that every slot will join.
  let started = process.new_name("engine_workers")
  supervision.worker(fn() {
    let starting = case process.register(process.self(), started) {
      Ok(Nil) -> size
      Error(Nil) -> 0
    }
    start(name, head, size, starting)
  })
}

fn start(
  name: Name(Message),
  head: Name(Nil),
  size: Int,
  starting: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(subject) {
    let selector =
      process.new_selector()
      |> process.select(subject)
      |> process.select_monitors(Ended)
    let active =
      process.named(head) |> option.from_result |> option.map(process.monitor)
    // Round a quarter to the nearest worker, halves up. One worker reserves none.
    let line = Line(head, active, [], { size + 2 } / 4, starting)
    actor.initialised(line) |> actor.selecting(selector) |> Ok
  })
  |> actor.on_message(fn(line, message) { actor.continue(next(line, message)) })
  |> actor.named(name)
  |> actor.start
}

fn next(line: Line, message: Message) -> Line {
  case message {
    Enter(worker:, first:) -> {
      let idle = Waiting(worker:, first:, monitor: process.monitor(worker))
      let waiting = list.append(line.waiting, [idle])
      let joined = Line(..line, waiting:)
      case line.active {
        None -> promote(joined)
        Some(_) -> {
          // The head may be asleep after asking for people's turns only.
          case few_left(line) && !few_left(joined) {
            True -> notify(line.head)
            False -> Nil
          }
          joined
        }
      }
    }
    Leave -> {
      // A delayed notice cannot remove a successor that already owns the name.
      case line.active, process.named(line.head) {
        Some(monitor), Error(Nil) -> {
          process.demonitor_process(monitor)
          promote(Line(..line, active: None))
        }
        _, _ -> line
      }
    }
    Work -> {
      notify(line.head)
      line
    }
    Ended(process.ProcessDown(monitor:, ..)) ->
      case line.active == Some(monitor) {
        True -> promote(Line(..line, active: None))
        False ->
          Line(
            ..line,
            waiting: list.filter(line.waiting, fn(w) { w.monitor != monitor }),
          )
      }
    Ended(process.PortDown(..)) -> line
    FewLeft(reply:) -> {
      process.send(reply, few_left(line))
      line
    }
  }
}

// Only the head asks. Count it and the workers actually waiting behind it,
// never slots that might still be busy with turns from before a restart.
fn few_left(line: Line) -> Bool {
  1 + list.length(line.waiting) <= line.reserve
}

fn promote(line: Line) -> Line {
  case line.waiting {
    [] -> line
    [idle, ..rest] ->
      case list.length(line.waiting) < line.starting {
        True -> line
        False ->
          case process.register(idle.worker, line.head) {
            Ok(Nil) -> {
              process.send(idle.first, Nil)
              Line(
                ..line,
                active: Some(idle.monitor),
                waiting: rest,
                starting: 0,
              )
            }
            // This worker died before its turn. Its monitor will remove it.
            Error(Nil) -> promote(Line(..line, waiting: rest))
          }
      }
  }
}

pub fn enter(name: Name(Message)) -> Nil {
  process.call_forever(process.named_subject(name), Enter(process.self(), _))
}

// A missing recipient is restarting. A timer drops the hint in that case.
fn notify(head: Name(Nil)) -> Nil {
  let _ = process.send_after(process.named_subject(head), 0, Nil)
  Nil
}

pub fn wake(name: Name(Message)) -> Nil {
  let _ = process.send_after(process.named_subject(name), 0, Work)
  Nil
}

/// Give up the name even if the line is down when the hub grants a turn.
pub fn leave(name: Name(Message), head: Name(Nil)) -> Nil {
  let _ = process.unregister(head)
  let _ = process.send_after(process.named_subject(name), 0, Leave)
  Nil
}

/// Do not lose an unresolved claim key if the line dies during the question.
pub fn few_are_left(name: Name(Message)) -> Bool {
  case process.named(name) {
    Error(Nil) -> True
    Ok(pid) -> {
      let monitor = process.monitor(pid)
      let reply = process.new_subject()
      let _ = process.send_after(process.named_subject(name), 0, FewLeft(reply))
      let few =
        process.new_selector()
        |> process.select(reply)
        |> process.select_specific_monitor(monitor, fn(_) { True })
        |> process.selector_receive_forever
      process.demonitor_process(monitor)
      few
    }
  }
}
