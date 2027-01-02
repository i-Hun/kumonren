//// The line of the idle workers of one engine. Only the first one asks the hub
//// for a turn: more of them would learn nothing more, and every question costs
//// the hub a transaction. The line also knows who works, and keeps the last idle
//// workers for the turns that people start: cards and schedules may take hours.

import gleam/erlang/process.{type Monitor, type Name, type Pid, type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision

pub type Message {
  Enter(worker: Pid, wake: Subject(Nil), first: Subject(Nil))
  Leave(worker: Pid)
  Work
  Ended(process.Down)
  FewLeft(reply: Subject(Bool))
}

type Idle {
  Idle(worker: Pid, first: Subject(Nil), wake: Subject(Nil), monitor: Monitor)
}

/// `size` is the number of all workers of the engine.
type Line {
  Line(size: Int, idle: List(Idle), busy: List(#(Pid, Monitor)))
}

pub fn supervised(
  name: Name(Message),
  size: Int,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(name, size) })
}

fn start(name: Name(Message), size: Int) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(subject) {
    let selector =
      process.new_selector()
      |> process.select(subject)
      |> process.select_monitors(Ended)
    actor.initialised(Line(size, [], [])) |> actor.selecting(selector) |> Ok
  })
  |> actor.on_message(fn(line, message) { actor.continue(next(line, message)) })
  |> actor.named(name)
  |> actor.start
}

fn next(line: Line, message: Message) -> Line {
  case message {
    Enter(worker:, wake:, first:) -> {
      let few = few_left(line)
      let line = ended(line, worker)
      let idle = Idle(worker:, first:, wake:, monitor: process.monitor(worker))
      case line.idle {
        [] -> Line(..line, idle: call_first([idle]))
        [head, ..] -> {
          // The head was refused the turns that it may ask for now.
          case few && !few_left(line) {
            True -> process.send(head.wake, Nil)
            False -> Nil
          }
          Line(..line, idle: list.append(line.idle, [idle]))
        }
      }
    }
    Leave(worker:) -> {
      let line = Line(..line, idle: without(line.idle, worker))
      Line(..line, busy: [#(worker, process.monitor(worker)), ..line.busy])
    }
    Work -> {
      case line.idle {
        [head, ..] -> process.send(head.wake, Nil)
        [] -> Nil
      }
      line
    }
    // A worker that ends, also by a crash, must not hold up the others.
    Ended(process.ProcessDown(pid:, ..)) -> {
      let line = ended(line, pid)
      Line(..line, idle: without(line.idle, pid))
    }
    Ended(process.PortDown(..)) -> line
    FewLeft(reply:) -> {
      process.send(reply, few_left(line))
      line
    }
  }
}

/// A quarter of the workers, rounded. An engine with one worker keeps none back,
/// or nothing automated would ever run there.
fn few_left(line: Line) -> Bool {
  line.size - list.length(line.busy) <= { line.size + 2 } / 4
}

fn ended(line: Line, worker: Pid) -> Line {
  let #(ended, busy) = list.partition(line.busy, fn(one) { one.0 == worker })
  list.each(ended, fn(one) { process.demonitor_process(one.1) })
  Line(..line, busy:)
}

fn without(line: List(Idle), worker: Pid) -> List(Idle) {
  case line {
    [first, ..rest] if first.worker == worker -> {
      process.demonitor_process(first.monitor)
      call_first(rest)
    }
    _ -> list.filter(line, fn(idle) { idle.worker != worker })
  }
}

fn call_first(line: List(Idle)) -> List(Idle) {
  case line {
    [] -> Nil
    [idle, ..] -> process.send(idle.first, Nil)
  }
  line
}

/// Waits until this worker is the first in the line. It stays the first until it
/// leaves or ends. If the line itself ends, so does every worker that waits
/// here, and all of them start again. The one that was asking goes on, so until
/// it gets a turn two ask.
pub fn enter(name: Name(Message), wake: Subject(Nil)) -> Nil {
  process.call_forever(process.named_subject(name), Enter(
    process.self(),
    wake,
    _,
  ))
}

/// A missing line is restarting. The next head will ask without a wake.
pub fn wake(name: Name(Message)) -> Nil {
  let _ = process.send_after(process.named_subject(name), 0, Work)
  Nil
}

/// This worker has a turn: the next one may ask at once.
pub fn leave(name: Name(Message)) -> Nil {
  process.send(process.named_subject(name), Leave(process.self()))
}

/// Whether the next turn may only be one that a person started. Without a line
/// nobody knows, and the next question is soon.
pub fn few_are_left(name: Name(Message)) -> Bool {
  case process.named(name) {
    Ok(_) -> process.call_forever(process.named_subject(name), FewLeft)
    Error(Nil) -> True
  }
}
