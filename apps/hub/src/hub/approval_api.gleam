//// The side of the person: the card of a waiting turn and their answer.

import approvals
import audit
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/mcp/call_list
import hub/mcp/caller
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
        tools(question),
        question.request_id,
      ))
      Some(Card(question, earlier))
    }
  }
}

/// What the card asks, above the text that says it whole.
pub fn title(question: approvals.Question) -> String {
  case question.tool == caller.call_tools {
    True -> "Allow these calls?"
    False -> "Allow " <> question.tool <> "?"
  }
}

/// Whose earlier calls the person should know of.
fn tools(question: approvals.Question) -> List(String) {
  case question.tool == caller.call_tools {
    True -> call_list.tools(question.arguments)
    False -> [question.tool]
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

/// Why an answer was not stored.
pub type Failure {
  Turn(sessions.Refusal)
  Question(approvals.Refusal)
}

/// The route and the page end here.
pub fn decide(
  context: Context,
  to: Answer,
  decision: String,
  digest: String,
  done: fn(String, Bool) -> Response,
) -> Response {
  let chosen = case decision {
    "approve" -> Ok(#(approvals.Approve, "approved"))
    "deny" -> Ok(#(approvals.Deny, "denied"))
    _ -> Error(Nil)
  }
  case chosen {
    Error(Nil) -> reply.problem("invalid_body", 422)
    Ok(#(decision, state)) ->
      case settle(context, to, decision, digest) {
        Ok(replayed) -> done(state, replayed)
        Error(Turn(refusal)) -> reply.refuse(refusal)
        Error(Question(refusal)) -> refused(refusal)
      }
  }
}

/// The answer of a person, from the web or from Mattermost. The answer and the
/// end of the wait are stored together. A repeat of an answer changes nothing
/// and gives `Ok(True)`.
pub fn settle(
  context: Context,
  to: Answer,
  decision: approvals.Decision,
  digest: String,
) -> Result(Bool, Failure) {
  let stored = {
    use tx <- storage.transaction(context.db, fn(failure) {
      NotStored(Question(unavailable(failure)))
    })
    use _ <- result.try(
      sessions.wake_turn(tx, to.session_id, to.turn_id)
      |> result.map_error(fn(refusal) { NotStored(Turn(refusal)) }),
    )
    use found <- result.try(
      approvals.find_question(tx, to.approval_id)
      |> result.map_error(fn(refusal) { NotStored(Question(refusal)) }),
    )
    use _ <- result.try(case found {
      Some(question) if question.turn_id == to.turn_id -> Ok(Nil)
      _ -> Error(NotStored(Question(approvals.UnknownRequest)))
    })
    case approvals.decide_in(tx, to.approval_id, to.person, digest, decision) {
      Ok(approvals.Done) -> Ok(Nil)
      // The turn may wait for another question by now: keep its wait.
      Ok(approvals.Repeated) -> Error(Replayed)
      Error(refusal) -> Error(NotStored(Question(refusal)))
    }
  }
  case stored {
    Ok(Nil) -> Ok(False)
    Error(Replayed) -> Ok(True)
    Error(NotStored(failure)) -> {
      record_refusal(context, to, failure)
      Error(failure)
    }
  }
}

fn record_refusal(context: Context, to: Answer, failure: Failure) -> Nil {
  case failure {
    Turn(_) -> Nil
    Question(refusal) ->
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
        approvals.Invalid(_)
        | approvals.DeniedByMode
        | approvals.RequestIdReused
        | approvals.UnknownRequest
        | approvals.ApprovalStale
        | approvals.Cancelled
        | approvals.AlreadyUsed
        | approvals.AlreadyDecided
        | approvals.Expired
        | approvals.Denied
        | approvals.NotDecided
        | approvals.TryAgain
        | approvals.Failed(_) -> Nil
      }
  }
}

/// Why the transaction of an answer was rolled back.
type Rollback {
  NotStored(Failure)
  Replayed
}

fn unavailable(failure: storage.Failure) -> approvals.Refusal {
  case failure {
    storage.Unavailable -> approvals.TryAgain
    storage.Constraint(name:) -> approvals.Failed(name)
    storage.Defect(detail:) -> approvals.Failed(detail)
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
    approvals.DeniedByMode
    | approvals.RequestIdReused
    | approvals.Denied
    | approvals.NotDecided
    | approvals.Failed(_) ->
      reply.defect("approvals: " <> string.inspect(refusal))
  }
}
