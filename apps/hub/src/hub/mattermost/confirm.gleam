//// `approve CODE` and `deny CODE`. The answer goes into the same record as the
//// one of the web, and the first one wins.

import approvals
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/reply
import mattermost
import sessions

/// What the person wrote.
pub type Choice {
  Approve
  Deny
}

/// Characters of an approval id that a person repeats: `send:` and 8 digits.
pub const code_length = 13

const unknown = "No such confirmation."

const answered = "This confirmation was already answered."

const expired = "This confirmation has expired."

/// What to tell the person, or an error to try the post again later. Only a
/// card that this account got in this channel counts, and only while the
/// account still belongs to the person it was shown to.
pub fn answer(
  context: Context,
  bot: Mattermost,
  channel: String,
  account: String,
  person: String,
  choice: Choice,
  code: String,
) -> Result(String, log.Postponed) {
  let code = string.lowercase(code)
  use messages <- result.try(case string.length(code) >= code_length {
    True ->
      mattermost.cards(bot.store, account, channel, code)
      |> log.failed("the cards")
    False -> Ok([])
  })
  case list.filter(messages, fn(message) { message.person_id == person }) {
    [message] ->
      case message.card {
        Some(card) -> {
          use owner <- result.try(
            access.owner(context, message.session_id)
            |> log.failed("the owner of a session"),
          )
          case owner == person {
            True -> decide(context, person, message.session_id, card, choice)
            False -> Ok(unknown)
          }
        }
        None -> Ok(unknown)
      }
    _ -> Ok(unknown)
  }
}

fn decide(
  context: Context,
  person: String,
  session_id: String,
  card: mattermost.Card,
  choice: Choice,
) -> Result(String, log.Postponed) {
  use found <- result.try(
    approvals.find_question(context.db, card.approval_id)
    |> log.failed("a question"),
  )
  case found {
    Some(question) -> {
      let to =
        approval_api.Answer(
          person,
          session_id,
          question.turn_id,
          card.approval_id,
        )
      let #(decision, done) = case choice {
        Approve -> #(approvals.Approve, "Approved.")
        Deny -> #(approvals.Deny, "Denied.")
      }
      case approval_api.settle(context, to, decision, card.action_digest) {
        Ok(reply.Applied) -> Ok(done)
        Ok(reply.Replayed) -> Ok(answered)
        Error(failure) -> refused(failure, question.state)
      }
    }
    _ -> Ok(unknown)
  }
}

fn refused(
  failure: approval_api.Failure,
  state: approvals.QuestionState,
) -> Result(String, log.Postponed) {
  case failure {
    approval_api.Question(refusal) ->
      case refusal {
        approvals.TryAgain -> Error(log.NoAnswer)
        approvals.Expired -> Ok(expired)
        approvals.AlreadyDecided | approvals.AlreadyUsed -> Ok(answered)
        approvals.Invalid(_)
        | approvals.DeniedByMode
        | approvals.RequestIdReused
        | approvals.UnknownRequest
        | approvals.NotAnApprover
        | approvals.ApprovalStale
        | approvals.Cancelled
        | approvals.Denied
        | approvals.NotDecided
        | approvals.Failed(_) -> Ok(unknown)
      }
    approval_api.Turn(refusal) ->
      case refusal {
        sessions.TryAgain -> Error(log.NoAnswer)
        // The turn ended: say what became of the question.
        sessions.TurnFinished ->
          Ok(case state {
            approvals.Approved | approvals.Denial | approvals.Used -> answered
            approvals.Lapsed -> expired
            approvals.Open | approvals.Withdrawn -> unknown
          })
        sessions.ModelNotSelected
        | sessions.OtherModel
        | sessions.ModelUnavailable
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
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.ClaimLost
        | sessions.TurnStopped
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.StoreDefect(_) -> {
          let _ = log.failed(Error(refusal), "an answer")
          Ok(unknown)
        }
      }
  }
}
