//// `approve CODE` and `deny CODE`. The answer goes into the same record as the
//// one of the web, and the first one wins.

import approvals
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/access
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import mattermost
import sessions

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
) -> Result(String, Nil) {
  let code = string.lowercase(code)
  use cards <- result.try(case string.length(code) >= code_length {
    True ->
      mattermost.cards(bot.store, account, channel, code)
      |> log.failed("the cards")
    False -> Ok([])
  })
  case list.filter(cards, fn(card) { card.person_id == person }) {
    [card] ->
      case card.approval_id, card.action_digest {
        Some(id), Some(digest) -> {
          use owner <- result.try(
            access.owner(context, card.session_id)
            |> log.failed("the owner of a session"),
          )
          case owner == person {
            True -> decide(context, person, card.session_id, id, digest, choice)
            False -> Ok(unknown)
          }
        }
        _, _ -> Ok(unknown)
      }
    _ -> Ok(unknown)
  }
}

fn decide(
  context: Context,
  person: String,
  session_id: String,
  approval_id: String,
  digest: String,
  choice: Choice,
) -> Result(String, Nil) {
  use found <- result.try(
    approvals.find_question(context.db, approval_id)
    |> log.failed("a question"),
  )
  case found {
    Some(question) -> {
      let to =
        approval_api.Answer(person, session_id, question.turn_id, approval_id)
      let #(decision, done) = case choice {
        Approve -> #(approvals.Approve, "Approved.")
        Deny -> #(approvals.Deny, "Denied.")
      }
      case approval_api.settle(context, to, decision, digest) {
        Ok(False) -> Ok(done)
        Ok(True) -> Ok(answered)
        Error(failure) -> refused(failure, question.state)
      }
    }
    _ -> Ok(unknown)
  }
}

fn refused(
  failure: approval_api.Failure,
  state: approvals.QuestionState,
) -> Result(String, Nil) {
  case failure {
    approval_api.Question(approvals.TryAgain)
    | approval_api.Turn(sessions.TryAgain) -> Error(Nil)
    approval_api.Question(approvals.Expired) -> Ok(expired)
    approval_api.Question(approvals.AlreadyDecided)
    | approval_api.Question(approvals.AlreadyUsed) -> Ok(answered)
    // The turn ended: say what became of the question.
    approval_api.Turn(sessions.TurnFinished) ->
      Ok(case state {
        approvals.Approved | approvals.Denial | approvals.Used -> answered
        approvals.Lapsed -> expired
        approvals.Open | approvals.Withdrawn -> unknown
      })
    approval_api.Question(_) -> Ok(unknown)
    approval_api.Turn(refusal) -> {
      let _ = log.failed(Error(refusal), "an answer")
      Ok(unknown)
    }
  }
}
