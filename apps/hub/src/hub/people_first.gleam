//// What a person asks goes before the work that the hub starts by itself: cards,
//// schedules and the parts of split work. An engine that has few workers left
//// asks for the turns of people only.

import delegation
import gleam/bool
import gleam/dynamic/decode
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/person_answers
import hub/reply
import pog
import rights
import session_message
import session_queue
import sessions
import wisp.{type Request, type Response}

/// The turns that this claim may get. An engine of an earlier version does not
/// say, and gets any.
pub fn claimable(
  request: Request,
  turns: sessions.TurnStore,
  next: fn(sessions.TurnStore) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  let decoder =
    decode.optional_field("people_only", False, decode.bool, decode.success)
  case decode.run(body, decoder) {
    Ok(True) -> next(session_queue.for_people(turns))
    Ok(False) -> next(turns)
    Error(_) -> reply.problem("invalid_body", 422)
  }
}

/// Automated turns count against the limit of the owner of their conversation,
/// the parts of split work as the turn that waits for them.
pub fn owned(
  transaction: pog.Connection,
  session_id: String,
  automated: Bool,
) -> Result(Nil, sessions.Refusal) {
  use <- bool.guard(!automated, Ok(Nil))
  use split <- result.try(
    delegation.of_part(transaction, session_id)
    |> result.map_error(session_message.failed),
  )
  case split {
    Some(split) ->
      session_queue.follow_lead(transaction, session_id, split.lead_turn_id)
      |> result.map_error(session_message.failed)
    None -> {
      use owner <- result.try(
        rights.session_owner(rights.in_transaction(transaction), session_id:)
        |> person_answers.or_local
        |> result.map_error(fn(refusal) {
          case refusal == rights.TryAgain {
            True -> sessions.TryAgain
            False -> sessions.StoreDefect(string.inspect(refusal))
          }
        }),
      )
      session_queue.keep_person(transaction, session_id, owner)
      |> result.map_error(session_message.failed)
    }
  }
}
