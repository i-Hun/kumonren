//// Copies only the public transcript, without opening a turn. The caller owns
//// authorization and the transaction, including ownership of the destination.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import sessions
import sessions/branch/sql
import sessions/domain
import sessions/values
import storage

pub type Boundary {
  UserMessage
  AssistantReply
}

pub type Request {
  Request(source: String, sequence: Int, boundary: Boundary, key: String)
}

pub fn check(request: Request) -> Result(Nil, sessions.Refusal) {
  use <- bool.guard(
    !values.is_id(request.source),
    Error(sessions.InvalidSessionId),
  )
  use <- bool.guard(
    !values.is_id(request.key),
    Error(sessions.InvalidRequestKey),
  )
  use <- bool.guard(
    request.sequence < 1 || request.sequence > 9_223_372_036_854_775_807,
    Error(sessions.InvalidSequence),
  )
  Ok(Nil)
}

pub fn lock_source(
  tx: pog.Connection,
  source: String,
) -> Result(Nil, sessions.Refusal) {
  use found <- result.try(query(sql.lock_source(tx, source)))
  case found.rows {
    [] -> Error(sessions.UnknownSession)
    [_, ..] -> Ok(Nil)
  }
}

/// Evidence for comparing the source's authority with an ordinary browser
/// conversation. Inspect it after taking the session lock.
pub fn source_properties(
  tx: pog.Connection,
  source: String,
) -> Result(#(String, Option(String), Bool, Bool), sessions.Refusal) {
  use found <- result.try(
    query(sql.source_properties(tx, source, domain.import_prefix)),
  )
  case found.rows {
    [] -> Error(sessions.UnknownSession)
    [row, ..] ->
      Ok(#(row.sandbox_name, row.model_name, row.browser_origin, row.restricted))
  }
}

/// Call with the source locked and authorized. A repeat does not take a new
/// snapshot, even if the source has since changed.
pub fn replay(
  tx: pog.Connection,
  request: Request,
) -> Result(Option(String), sessions.Refusal) {
  use found <- result.try(
    query(sql.find_replay(tx, request.source, request.key)),
  )
  let assistant = request.boundary == AssistantReply
  case found.rows {
    [] -> Ok(None)
    [row, ..]
      if row.sequence == request.sequence && row.assistant == assistant
    -> Ok(Some(row.name))
    [_, ..] -> Error(sessions.RequestKeyReused)
  }
}

/// The source is locked; the caller has already checked for a replay. Text
/// renderers remove attachment annotations and hub notes, which are not history.
pub fn copy(
  tx: pog.Connection,
  request: Request,
  destination: String,
  name: String,
  model: String,
  sandbox: String,
  user_text: fn(String) -> String,
  assistant_text: fn(String, String) -> Result(String, sessions.Refusal),
) -> Result(Nil, sessions.Refusal) {
  let assistant = request.boundary == AssistantReply
  use found <- result.try(
    query(sql.public_prefix(tx, request.source, request.sequence, assistant)),
  )
  use edge <- result.try(
    list.last(found.rows) |> result.replace_error(sessions.UnknownMessage),
  )
  use <- bool.guard(
    !assistant && string.trim(user_text(edge.body)) == "",
    Error(sessions.UnknownMessage),
  )
  use rows <- result.try(
    list.try_map(found.rows, fn(row) {
      let body = user_text(row.body)
      use answer <- result.map(case row.answer_turn {
        "" -> Ok(row.answer)
        turn -> assistant_text(turn, row.answer)
      })
      #(body, answer)
    }),
  )
  let #(bodies, answers) =
    list.filter(rows, fn(row) { row.0 != "" || row.1 != "" }) |> list.unzip
  use <- bool.guard(bodies == [], Error(sessions.UnknownMessage))
  query(sql.write_branch(
    tx,
    destination,
    sandbox,
    model,
    name,
    bodies,
    answers,
    request.source,
    request.key,
    request.sequence,
    assistant,
  ))
  |> result.replace(Nil)
}

fn query(
  value: Result(value, pog.QueryError),
) -> Result(value, sessions.Refusal) {
  result.map_error(value, fn(error) {
    case storage.failure(error) {
      storage.Unavailable -> sessions.TryAgain
      storage.Constraint(detail) | storage.Defect(detail) ->
        sessions.StoreDefect(detail)
    }
  })
}
