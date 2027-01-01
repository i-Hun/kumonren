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

/// The name of the fact that holds the number of the part.
pub const part_fact = "text_part"

/// The only agent whose reply a person may read as it comes. The reply of the
/// comparison holds a private draft and citations that nobody checked yet.
const shown_agent = "personal"

/// Why no more text of a request can be shown.
pub type NotShown {
  ClaimRefused(sessions.Refusal)
  TextRefused(history.Refusal)
  EventRefused(storage.Failure)
}

/// Whether people may watch the replies of this agent.
pub fn may_show(grant: identity.Grant) -> Bool {
  grant.agent == shown_agent
}

/// Stores the next part of the text of a request. The reason of an `Error` is in
/// the log, never the text.
pub fn show(
  context: Context,
  grant: identity.Grant,
  request_id: String,
  text: String,
) -> Result(Nil, NotShown) {
  let stored = {
    use transaction <- storage.transaction(
      context.database,
      on_failure: EventRefused,
    )
    use _ <- result.try(
      sessions.lock_claim(
        transaction,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.map_error(ClaimRefused),
    )
    use part <- result.try(
      history.add_text_part(transaction, turn_id: grant.turn_id, text:)
      |> result.map_error(TextRefused),
    )
    let facts = [
      #("request_id", audit.Code(request_id)),
      #(part_fact, audit.Number(part)),
    ]
    audit.record(
      transaction,
      audit.Event(turn_id: grant.turn_id, kind:, facts: dict.from_list(facts)),
    )
    |> result.map_error(EventRefused)
  }
  use not_shown <- result.map_error(stored)
  report(not_shown)
  not_shown
}

/// The end of a turn is no defect.
fn report(not_shown: NotShown) -> Nil {
  let log = fn() {
    wisp.log_error("reply text not shown: " <> string.inspect(not_shown))
  }
  case not_shown {
    TextRefused(_) -> log()
    ClaimRefused(refusal) ->
      case refusal {
        // The turn ended or went to another engine while the model still wrote.
        sessions.TurnStopped | sessions.ClaimLost | sessions.TurnFinished -> Nil
        sessions.ModelNotSelected
        | sessions.OtherModel
        | sessions.OtherAgent
        | sessions.ModelUnavailable
        | sessions.AgentQuarantined
        | sessions.InvalidSessionId
        | sessions.InvalidRequestKey
        | sessions.InvalidTurnId
        | sessions.InvalidClaimKey
        | sessions.InvalidCode
        | sessions.InvalidSandboxName
        | sessions.InvalidClaimNumber
        | sessions.InvalidLease
        | sessions.InvalidSequence
        | sessions.EmptyText
        | sessions.EmptyAnswer
        | sessions.NullCharacter
        | sessions.TextTooLong(_)
        | sessions.RequestKeyReused
        | sessions.SharedConversation
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.TryAgain
        | sessions.StoreDefect(_) -> log()
      }
    EventRefused(failure) ->
      case failure {
        storage.Constraint("turn_has_ended") -> Nil
        storage.Constraint(_) | storage.Unavailable | storage.Defect(_) -> log()
      }
  }
}
