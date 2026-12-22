//// The text of an answer on its way to a person who watches the turn. A part
//// is a numbered event of the journal and a text in the history, stored
//// together or not at all. The journal itself never holds the text.

import audit
import gleam/dict
import gleam/result
import gleam/string
import history
import hub/context.{type Context}
import identity
import sessions
import storage
import wisp

/// The kind of the event. Its facts are `request_id`, the paid request that
/// wrote the text, and `text_part`, the number of the part in the history.
pub const kind = "reply.text"

pub const part_fact = "text_part"

/// The only agent whose reply a person may read as it comes. The reply of the
/// comparison holds a private draft and citations that nobody checked yet.
const shown_agent = "personal"

type NotShown {
  ClaimRefused(sessions.Refusal)
  TextRefused(history.Refusal)
  EventRefused(storage.Failure)
}

pub fn may_show(grant: identity.Grant) -> Bool {
  grant.agent == shown_agent
}

/// Stores the next part of the text of a request. An `Error` means that no more
/// of it can be shown: the turn ended, or the store refused. The reason is in
/// the log, never the text.
pub fn show(
  context: Context,
  grant: identity.Grant,
  request_id: String,
  text: String,
) -> Result(Nil, Nil) {
  let stored = {
    use tx <- storage.transaction(context.db, on_failure: EventRefused)
    // The turn stays locked until the part is stored. The lease is held for one
    // second for the reason given in `turn_access.still_holds`.
    use _ <- result.try(
      sessions.hold_claim(
        tx,
        turn_id: grant.turn_id,
        claim_number: grant.claim_number,
        lease_seconds: 1,
      )
      |> result.map_error(ClaimRefused),
    )
    use part <- result.try(
      history.add_text_part(tx, turn_id: grant.turn_id, text:)
      |> result.map_error(TextRefused),
    )
    let facts = [
      #("request_id", audit.Code(request_id)),
      #(part_fact, audit.Number(part)),
    ]
    audit.record(
      tx,
      audit.Event(turn_id: grant.turn_id, kind:, facts: dict.from_list(facts)),
    )
    |> result.map_error(EventRefused)
  }
  use not_shown <- result.map_error(stored)
  case not_shown {
    // The turn ended or went to another engine while the model still wrote.
    ClaimRefused(sessions.TurnStopped)
    | ClaimRefused(sessions.ClaimLost)
    | ClaimRefused(sessions.TurnFinished)
    | EventRefused(storage.Constraint("turn_has_ended")) -> Nil
    ClaimRefused(_) | TextRefused(_) | EventRefused(_) ->
      wisp.log_error("reply text not shown: " <> string.inspect(not_shown))
  }
}
