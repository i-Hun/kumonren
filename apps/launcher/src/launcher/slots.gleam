//// Counts the open connections of each caller of the gate, so that one sandbox
//// cannot take them all. A slot is free again when its process ends.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Monitor, type Pid, type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}

pub type Slots =
  process.Name(Message)

pub opaque type Message {
  Take(caller: String, holder: Pid, reply: Subject(Bool))
  Gone(process.Down)
}

const answer_ms = 5000

pub fn supervised(slots: Slots, per_caller: Int) -> ChildSpecification(Nil) {
  use <- supervision.worker
  actor.new_with_initialiser(1000, fn(self) {
    let selector =
      process.new_selector()
      |> process.select(self)
      |> process.select_monitors(Gone)
    actor.initialised(dict.new())
    |> actor.selecting(selector)
    |> actor.returning(Nil)
    |> Ok
  })
  |> actor.named(slots)
  |> actor.on_message(fn(held, message) {
    actor.continue(answer(held, message, per_caller))
  })
  |> actor.start
}

/// Whether the caller may have one more connection, held by this process.
pub fn take(slots: Slots, caller: String) -> Bool {
  process.call(process.named_subject(slots), answer_ms, Take(
    caller,
    process.self(),
    _,
  ))
}

fn answer(
  held: Dict(Monitor, String),
  message: Message,
  per_caller: Int,
) -> Dict(Monitor, String) {
  case message {
    Take(caller:, holder:, reply:) -> {
      let open = list.count(dict.values(held), fn(other) { other == caller })
      process.send(reply, open < per_caller)
      case open < per_caller {
        True -> dict.insert(held, process.monitor(holder), caller)
        False -> held
      }
    }
    Gone(process.ProcessDown(monitor:, ..)) -> dict.delete(held, monitor)
    Gone(process.PortDown(..)) -> held
  }
}
