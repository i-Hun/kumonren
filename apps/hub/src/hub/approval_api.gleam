//// The side of the person: the card of a waiting turn and their answer.

import approvals
import audit
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/record
import hub/reply
import sessions
import storage
import wisp.{type Request, type Response}

pub type Card {
  Card(question: approvals.Question, earlier_unknown: Bool)
}

/// The question that this waiting turn shows, if it still takes an answer.
pub fn card(
  context: Context,
  turn_id: String,
) -> Result(Option(Card), approvals.Refusal) {
  use question <- result.try(approvals.open_question(context.db, turn_id))
  case question {
    None -> Ok(None)
    Some(question) -> {
      use earlier <- result.map(approvals.earlier_unknown(
        context.db,
        turn_id,
        question.tool,
        question.request_id,
      ))
      Some(Card(question, earlier))
    }
  }
}

pub fn to_json(card: Card) -> json.Json {
  let question = card.question
  json.object([
    #("id", json.string(question.request_id)),
    #("tool", json.string(question.tool)),
    #("arguments", json.string(question.arguments)),
    #("action_digest", json.string(question.action_digest)),
    #("expires_at", json.string(question.expires_at)),
    #("earlier_outcome_unknown", json.bool(card.earlier_unknown)),
  ])
}

/// What a person answers, and to which card.
pub type Answer {
  Answer(
    person: String,
    session_id: String,
    turn_id: String,
    approval_id: String,
  )
}

pub fn answer(request: Request, context: Context, to: Answer) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use decision <- decode.field("decision", decode.string)
    use digest <- decode.field("action_digest", decode.string)
    decode.success(#(decision, digest))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(decision, digest)) ->
      decide(context, to, decision, digest, fn(state, replayed) {
        reply.ok(
          [
            #("state", json.string(state)),
            #("replayed", json.bool(replayed)),
          ],
          200,
        )
      })
  }
}

type Failure {
  Turn(sessions.Refusal)
  Question(approvals.Refusal)
  Replayed
}

/// The answer and the end of the wait are stored together. A repeat of an
/// answer changes nothing.
pub fn decide(
  context: Context,
  to: Answer,
  decision: String,
  digest: String,
  done: fn(String, Bool) -> Response,
) -> Response {
  case decision {
    "approve" ->
      store(context, to, approvals.Approve, digest, done("approved", _))
    "deny" -> store(context, to, approvals.Deny, digest, done("denied", _))
    _ -> reply.problem("invalid_body", 422)
  }
}

fn store(
  context: Context,
  to: Answer,
  decision: approvals.Decision,
  digest: String,
  done: fn(Bool) -> Response,
) -> Response {
  let stored = {
    use tx <- storage.transaction(context.db, fn(failure) {
      case failure {
        storage.Unavailable -> Question(approvals.TryAgain)
        storage.Constraint(name:) -> Question(approvals.Failed(name))
        storage.Defect(detail:) -> Question(approvals.Failed(detail))
      }
    })
    use _ <- result.try(
      sessions.wake_turn(tx, to.session_id, to.turn_id)
      |> result.map_error(Turn),
    )
    use found <- result.try(
      approvals.find_question(tx, to.approval_id)
      |> result.map_error(Question),
    )
    use _ <- result.try(case found {
      Some(question) if question.turn_id == to.turn_id -> Ok(Nil)
      _ -> Error(Question(approvals.UnknownRequest))
    })
    case approvals.decide_in(tx, to.approval_id, to.person, digest, decision) {
      Ok(approvals.Done) -> Ok(Nil)
      // The turn may wait for another question by now: keep its wait.
      Ok(approvals.Repeated) -> Error(Replayed)
      Error(refusal) -> Error(Question(refusal))
    }
  }
  case stored {
    Ok(Nil) -> done(False)
    Error(Replayed) -> done(True)
    Error(Turn(refusal)) -> reply.refuse(refusal)
    Error(Question(refusal)) -> {
      case refusal {
        approvals.NotAnApprover ->
          record.keep(
            context,
            record.action(
              audit.Person(to.person),
              None,
              "approval.answer",
              to.approval_id,
              audit.Denied,
            ),
          )
        _ -> Nil
      }
      refused(refusal)
    }
  }
}

fn refused(refusal: approvals.Refusal) -> Response {
  case refusal {
    approvals.Invalid(_) -> reply.problem("invalid_body", 422)
    approvals.UnknownRequest -> reply.problem("unknown_approval", 404)
    approvals.NotAnApprover -> reply.problem("not_an_approver", 403)
    approvals.ApprovalStale -> reply.problem("approval_stale", 409)
    approvals.Expired -> reply.problem("approval_expired", 409)
    approvals.AlreadyDecided | approvals.AlreadyUsed | approvals.Cancelled ->
      reply.problem("approval_closed", 409)
    approvals.TryAgain -> reply.problem("try_again", 503)
    other -> reply.defect("approvals: " <> string.inspect(other))
  }
}
