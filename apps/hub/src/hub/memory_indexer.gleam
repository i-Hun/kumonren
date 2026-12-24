//// Keeps the index of the search engine for memory records up to date, and
//// builds it when there is none. A search does not wait for this: rights and
//// texts are read from the database.

import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/guard
import memory
import pog
import wisp

const every_ms = 2000

type Outcome =
  Result(memory.IndexPass, memory.Refusal)

type State {
  State(tick: Subject(Nil), last: Option(Outcome))
}

/// What the log is told, by its level.
pub type News {
  Note(text: String)
  Trouble(text: String)
  Fault(text: String)
}

pub fn supervised(
  db: pog.Connection,
  engine: memory.Engine,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(db, engine, period_ms: every_ms) })
}

pub fn start(
  db: pog.Connection,
  engine: memory.Engine,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(State(tick:, last: None))
    |> actor.selecting(process.new_selector() |> process.select(tick))
    |> Ok
  })
  |> actor.on_message(fn(state, _) {
    let last = pass(db, engine, state.last)
    process.send_after(state.tick, period_ms, Nil)
    actor.continue(State(..state, last:))
  })
  |> actor.start
}

/// Returns the outcome to compare the next one with.
fn pass(
  db: pog.Connection,
  engine: memory.Engine,
  last: Option(Outcome),
) -> Option(Outcome) {
  let answer = process.new_subject()
  guard.run("memory index not updated", fn() {
    process.send(answer, memory.update_index(db, engine))
  })
  case process.receive(answer, within: 0) {
    // Told by the guard, or by the hub that has the lease.
    Error(Nil) | Ok(Ok(memory.Busy)) -> last
    Ok(Ok(memory.Updated) as outcome)
    | Ok(Ok(memory.NeedsRebuild) as outcome)
    | Ok(Error(_) as outcome) -> {
      case news(last, outcome) {
        Some(Note(text)) -> wisp.log_notice(text)
        Some(Trouble(text)) -> wisp.log_warning(text)
        Some(Fault(text)) -> wisp.log_error(text)
        None -> Nil
      }
      Some(outcome)
    }
  }
}

/// A pass comes every two seconds, so only a change of the outcome is told.
pub fn news(last: Option(Outcome), outcome: Outcome) -> Option(News) {
  use <- bool.guard(when: last == Some(outcome), return: None)
  case outcome {
    Ok(memory.Busy) -> None
    Ok(memory.Updated) ->
      option.map(last, fn(_) { Note("memory index: up to date again") })
    Ok(memory.NeedsRebuild) ->
      Some(Fault(
        "memory index: it belongs to another engine, nobody can search until"
        <> " the command rebuild-memory-index has run",
      ))
    Error(refusal) -> {
      let text = "memory index not updated: " <> reason(refusal)
      case refusal {
        memory.TryAgain -> Some(Trouble(text))
        memory.Invalid(_)
        | memory.NotFound
        | memory.Denied
        | memory.IdReused
        | memory.IndexNotReady
        | memory.Failed(_) -> Some(Fault(text))
      }
    }
  }
}

fn reason(refusal: memory.Refusal) -> String {
  case refusal {
    memory.TryAgain -> "no answer from the database or the search engine"
    memory.Failed(detail:) -> detail
    memory.Invalid(_)
    | memory.NotFound
    | memory.Denied
    | memory.IdReused
    | memory.IndexNotReady -> string.inspect(refusal)
  }
}

/// The command `rebuild-memory-index`: gives the index to this engine.
pub fn rebuild(
  db: pog.Connection,
  engine: memory.Engine,
) -> Result(String, String) {
  use records <- result.try(
    memory.rebuild_index(db, engine)
    |> result.map_error(fn(refusal) {
      "the memory index is not complete: " <> reason(refusal)
    }),
  )
  case records {
    Some(count) ->
      Ok(
        "memory index: "
        <> engine.name
        <> ", "
        <> int.to_string(count)
        <> " records",
      )
    None ->
      Error("a hub is working on the memory index, run the command again later")
  }
}
