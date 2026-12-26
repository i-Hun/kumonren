//// The script of a run between the hub and an engine (ADR-0094): the claim of
//// the turn of the run names it, and the engine runs it before the model.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/reply
import sessions
import triggers
import wisp.{type Response}

/// The longest that a script may run.
const timeout_seconds = 300

/// The fields that the claim of this turn adds: none unless its message is that
/// of a run with a script.
pub fn of_claim(
  context: Context,
  session_id: String,
  turn_id: String,
  next: fn(List(#(String, Json))) -> Response,
) -> Response {
  case script(context, session_id, turn_id) {
    Error(Unread) -> reply.problem("try_again", 503)
    Ok(None) -> next([])
    Ok(Some(script)) ->
      next([
        #(
          "script",
          json.object([
            #("command", json.string(script)),
            #("timeout_seconds", json.int(timeout_seconds)),
          ]),
        ),
      ])
  }
}

/// The store gave no answer.
type Unread {
  Unread
}

fn script(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Option(String), Unread) {
  use of_session <- result.try(
    triggers.scripts(context.db, session_id) |> result.replace_error(Unread),
  )
  case of_session {
    [] -> Ok(None)
    _ -> {
      use entries <- result.map(
        sessions.read_session(context.turns, session_id:)
        |> result.replace_error(Unread),
      )
      list.find(entries, fn(entry) {
        option.map(entry.turn, fn(turn) { turn.turn_id }) == Some(turn_id)
      })
      |> result.try(fn(entry) {
        use command <- result.try(list.key_find(of_session, entry.text))
        // Runs are bound by text. Copying the message of a cancelled run must
        // not give an ordinary turn its command.
        case
          list.any(entries, fn(earlier) {
            earlier.sequence < entry.sequence
            && earlier.correction == Some(sessions.Cancelled)
            && earlier.text == entry.text
          })
        {
          True -> Error(Nil)
          False -> Ok(command)
        }
      })
      |> option.from_result
    }
  }
}
