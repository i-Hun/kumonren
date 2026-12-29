//// Which version of a person's instructions a turn works with. Only
//// the person's own agent gets them: not the agent of a team, not one that
//// people wrote, and no turn that a program asked for. They reach the model and
//// nothing else: no right and no confirmation is read from them.

import api_keys
import audit
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/key_session
import hub/written_agent.{type Answering}
import instructions
import pog
import rights.{type SessionRight}
import sessions
import storage
import wisp

/// The kind of the event that says which version a turn works with.
pub const kind = "instructions.version"

/// Nobody knows now.
pub type Stop {
  Unknown
}

/// The text of a turn that an engine claimed, empty when it gets none.
///
/// It is the version that was in use when the turn was opened. The first claim
/// writes its number into the journal of the turn, so a later claim goes on with
/// the same one.
pub fn at_claim(
  context: Context,
  right: SessionRight,
  session_id: String,
  turn_id: String,
  claim_number: Int,
  written: Option(Answering),
) -> Result(String, Stop) {
  use <- bool.guard(context.reports != [] || option.is_some(written), Ok(""))
  use person <- result.try(asking_person(context, right, session_id))
  case person {
    None -> Ok("")
    Some(person) -> {
      use transaction <- storage.transaction(
        context.database,
        on_failure: failed,
      )
      use _ <- result.try(
        sessions.lock_claim(transaction, session_id, turn_id, claim_number)
        |> result.replace_error(Unknown),
      )
      version_of_turn(transaction, person, turn_id)
    }
  }
}

/// The person whose own agent this conversation is with, when they ask it
/// themselves. A program must not read them through the answers.
fn asking_person(
  context: Context,
  right: SessionRight,
  session_id: String,
) -> Result(Option(String), Stop) {
  use <- bool.guard(option.is_some(right.team), Ok(None))
  case api_keys.payer(context.database, session_id:) {
    Ok(None) -> Ok(Some(right.person))
    Ok(Some(_)) -> Ok(None)
    Error(trouble) -> {
      key_session.log(trouble)
      Error(Unknown)
    }
  }
}

fn version_of_turn(
  transaction: pog.Connection,
  person: String,
  turn_id: String,
) -> Result(String, Stop) {
  use events <- result.try(
    audit.events(transaction, turn_id) |> result.map_error(failed),
  )
  use found <- result.try(case recorded(events), events {
    Some(number), _ ->
      instructions.version(transaction, person:, number:)
      |> result.map_error(failed)
    None, [opened, ..] -> {
      use found <- result.try(
        instructions.in_use_at(transaction, person:, moment: opened.created_at)
        |> result.map_error(failed),
      )
      case found {
        None -> Ok(None)
        Some(version) ->
          audit.record(transaction, event(turn_id, version.number))
          |> result.replace(found)
          |> result.map_error(failed)
      }
    }
    None, [] -> Ok(None)
  })
  Ok(case found {
    Some(version) -> version.text
    None -> ""
  })
}

fn recorded(events: List(audit.Recorded)) -> Option(Int) {
  list.find_map(events, fn(found) {
    use <- bool.guard(found.event.kind != kind, Error(Nil))
    case dict.get(found.event.facts, "version") {
      Ok(audit.Number(version)) -> Ok(version)
      Ok(audit.Code(_)) | Error(Nil) -> Error(Nil)
    }
  })
  |> option.from_result
}

fn event(turn_id: String, number: Int) -> audit.Event {
  let facts = [#("version", audit.Number(number))]
  audit.Event(turn_id:, kind:, facts: dict.from_list(facts))
}

fn failed(failure: storage.Failure) -> Stop {
  case failure {
    storage.Unavailable -> Unknown
    storage.Constraint(_) | storage.Defect(_) -> {
      wisp.log_error("instructions: " <> string.inspect(failure))
      Unknown
    }
  }
}
