//// Keeps the index of the search engine for memory records up to date, and
//// builds it when there is none. A search does not wait for this: rights and
//// texts are read from the database.

import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/company
import hub/guard
import hub/memory_setting
import memory
import pog
import wisp

const every_ms = 2000

/// Between two attempts of the command.
const pause_ms = 1000

/// How often the command `rebuild-memory-index` waits for a hub that works on
/// the index: five minutes in all.
pub const patience = 300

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

/// For the tree of the hub.
pub fn supervised(
  database: pog.Connection,
  engine: memory.Engine,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(database, engine, period_ms: every_ms) })
}

/// The first pass comes after one period.
pub fn start(
  database: pog.Connection,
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
    let last = pass(database, engine, state.last)
    process.send_after(state.tick, period_ms, Nil)
    actor.continue(State(..state, last:))
  })
  |> actor.start
}

/// Returns the outcome to compare the next one with.
fn pass(
  database: pog.Connection,
  engine: memory.Engine,
  last: Option(Outcome),
) -> Option(Outcome) {
  let answer = process.new_subject()
  guard.run("memory index not updated", fn() {
    process.send(answer, memory.update_index(database, engine))
  })
  case process.receive(answer, within: 0) {
    // Told by the guard, or by the hub that has the lease.
    Error(Nil) | Ok(Ok(memory.Busy)) -> last
    Ok(Ok(memory.Updated(..)) as outcome)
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

/// A pass comes every two seconds, so only a change of the outcome is told, and
/// each refused record once: the next pass leaves it out.
pub fn news(last: Option(Outcome), outcome: Outcome) -> Option(News) {
  let again = last == Some(outcome)
  case outcome {
    Ok(memory.Updated(refused: [_, ..] as ids)) ->
      Some(Trouble(
        "memory index: the engine refused these records, nobody finds them"
        <> " until they are corrected, or, if the engine server was at fault,"
        <> " until the command rebuild-memory-index has run: "
        <> string.join(ids, ", "),
      ))
    _ if again -> None
    Ok(memory.Busy) -> None
    Ok(memory.Updated(refused: [])) ->
      case last {
        None | Some(Ok(memory.Updated(..))) -> None
        Some(Ok(memory.Busy))
        | Some(Ok(memory.NeedsRebuild))
        | Some(Error(_)) -> Some(Note("memory index: up to date again"))
      }
    Ok(memory.NeedsRebuild) ->
      Some(Fault(
        "memory index: it belongs to another engine, nobody can search until"
        <> " the command rebuild-memory-index has run",
      ))
    Error(refusal) -> {
      let text = "memory index not updated: " <> reason(refusal)
      case refusal {
        memory.TryAgain(_) -> Some(Trouble(text))
        memory.Invalid(_)
        | memory.NotFound
        | memory.Denied
        | memory.IdReused
        | memory.IndexNotReady
        | memory.Deleted
        | memory.Failed(_) -> Some(Fault(text))
      }
    }
  }
}

fn reason(refusal: memory.Refusal) -> String {
  case refusal {
    memory.TryAgain(detail:) | memory.Failed(detail:) -> detail
    memory.Invalid(_)
    | memory.NotFound
    | memory.Denied
    | memory.IdReused
    | memory.IndexNotReady
    | memory.Deleted -> string.inspect(refusal)
  }
}

/// Why the command `rebuild-memory-index` did not end with a complete index.
pub type NotRebuilt {
  NotComplete(memory.Refusal)
  /// Somebody else worked on the index all the time.
  HubAtWork
}

/// For the terminal.
pub fn not_rebuilt_to_string(failure: NotRebuilt) -> String {
  case failure {
    NotComplete(refusal) ->
      "the memory index is not complete, run the command again, also when search"
      <> " works by then: another engine may still hold texts of records: "
      <> reason(refusal)
    HubAtWork ->
      "a hub is working on the memory index, run the command again later"
  }
}

/// The command `rebuild-memory-index`: gives the index to this engine, and then
/// clears the `others`, so that there is never a second index. `Error` is an
/// engine whose settings are wrong. While someone else works on the index it
/// tries again, `patience` times.
pub fn rebuild(
  database: pog.Connection,
  engine: memory.Engine,
  others: List(Result(memory.Engine, company.Problem)),
  patience patience: Int,
) -> Result(String, NotRebuilt) {
  use built <- result.try(
    memory.rebuild_index(database, engine)
    |> result.map_error(NotComplete),
  )
  case built {
    Some(memory.Rebuilt(records:, refused:)) ->
      Ok(
        "memory index: "
        <> engine.name
        <> ", "
        <> int.to_string(records)
        <> " records"
        <> case refused {
          [] -> ""
          _ ->
            ", "
            <> int.to_string(list.length(refused))
            <> " of them refused by the engine: "
            <> string.join(refused, ", ")
        }
        <> string.concat(list.map(others, fn(other) { "\n" <> cleared(other) })),
      )
    None if patience > 0 -> {
      process.sleep(pause_ms)
      rebuild(database, engine, others, patience: patience - 1)
    }
    None -> Error(HubAtWork)
  }
}

/// The new index works whatever happens here, so a failure is no `Error`, but it
/// is never silent: that engine keeps the texts, also of records deleted later.
fn cleared(other: Result(memory.Engine, company.Problem)) -> String {
  let kept = fn(engine: String, why: String) -> String {
    "WARNING: "
    <> engine
    <> " may still hold texts of records, it was not cleared: "
    <> why
    <> ". Start it, or correct its settings, and run rebuild-memory-index again,"
    <> " or delete its data (in Compose the volume memory-index)."
  }
  case other {
    Error(problem) ->
      kept("the other engine", memory_setting.problem_to_string(problem))
    Ok(engine) ->
      case memory.clear_index(engine) {
        Ok(Nil) -> "memory index: " <> engine.name <> " holds no records now"
        Error(refusal) -> kept("the engine " <> engine.name, reason(refusal))
      }
  }
}
