//// The line of the idle workers of one engine. Only the first one asks the hub
//// for a turn: more of them would learn nothing more, and every question costs
//// the hub a transaction.

import gleam/erlang/process.{type Monitor, type Name, type Pid, type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision

pub type Message {
  Enter(worker: Pid, wake: Subject(Nil), first: Subject(Nil))
  Leave(worker: Pid)
  Work
  Ended(process.Down)
}

type Idle {
  Idle(worker: Pid, first: Subject(Nil), wake: Subject(Nil), monitor: Monitor)
}

pub fn supervised(name: Name(Message)) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(name) })
}

fn start(name: Name(Message)) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(subject) {
    let selector =
      process.new_selector()
      |> process.select(subject)
      |> process.select_monitors(Ended)
    actor.initialised([]) |> actor.selecting(selector) |> Ok
  })
  |> actor.on_message(fn(line, message) { actor.continue(next(line, message)) })
  |> actor.named(name)
  |> actor.start
}

fn next(line: List(Idle), message: Message) -> List(Idle) {
  case message {
    Enter(worker:, wake:, first:) -> {
      let idle = Idle(worker:, first:, wake:, monitor: process.monitor(worker))
      case line {
        [] -> call_first([idle])
        [_, ..] -> list.append(line, [idle])
      }
    }
    Leave(worker:) -> without(line, worker)
    Work -> {
      case line {
        [head, ..] -> process.send(head.wake, Nil)
        [] -> Nil
      }
      line
    }
    // A worker that ends, also by a crash, must not hold up the others.
    Ended(process.ProcessDown(pid:, ..)) -> without(line, pid)
    Ended(process.PortDown(..)) -> line
  }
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
