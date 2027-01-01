//// The side of the person: the card of a waiting turn and their answer.

import approvals
import audit
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/approval_target
import hub/context.{type Context}
import hub/keyed_prepared
import hub/keyed_private
import hub/mcp/caller
import hub/named_approvers
import hub/record
import hub/reply
import hub/team_approvers
import sessions
import storage
import turn_sessions
import wisp.{type Request, type Response}

/// A question and a warning: an earlier send of the same tool in this turn may
/// have arrived. `waits_for` names who may answer it when the person of the
/// conversation may not; it is empty when they may.
pub type Card {
  Card(
    question: approvals.Question,
    earlier_calls: EarlierCalls,
    waits_for: List(String),
    private_review: Bool,
  )
}

/// The earlier calls of the same tool in the turn.
pub type EarlierCalls {
  /// One of them may have been sent.
  OutcomeUnknown
  OutcomesKnown
}

/// The question that this waiting turn shows, if it still takes an answer.
pub fn card(
  context: Context,
  turn_id: String,
) -> Result(Option(Card), approvals.Refusal) {
  use question <- result.try(approvals.open_question(context.database, turn_id))
  case question {
    None -> Ok(None)
    Some(question) -> {
      let private_review =
        question.tool == keyed_prepared.tool
        && keyed_prepared.is_private(question.arguments)
      let question =
        approvals.Question(
          ..question,
          arguments: approval_target.shown(question.arguments),
        )
      use earlier_calls <- result.try(earlier(context, question))
      use waits_for <- result.map(waits_for(context, question))
      Some(Card(question:, earlier_calls:, waits_for:, private_review:))
    }
  }
}

/// A single approval can cover a whole list of calls.
pub fn is_group(question: approvals.Question) -> Bool {
  question.tool == caller.call_tools
}

/// What the card asks, above the text that says it whole.
pub fn title(question: approvals.Question) -> String {
  case is_group(question) {
    True -> "Allow these calls?"
    False -> "Allow " <> question.tool <> "?"
  }
}

/// Whether a call of the same tools in this turn may have arrived.
pub fn earlier(
  context: Context,
  question: approvals.Question,
) -> Result(EarlierCalls, approvals.Refusal) {
  use unknown <- result.map(approvals.earlier_unknown(
    context.database,
    question.turn_id,
    named_approvers.tools(question.tool, question.arguments),
    question.request_id,
  ))
  case unknown {
    True -> OutcomeUnknown
    False -> OutcomesKnown
  }
}

/// The names of those who may answer, when the person of the conversation is not
/// one of them.
fn waits_for(
  context: Context,
  question: approvals.Question,
) -> Result(List(String), approvals.Refusal) {
  use #(owner, session) <- result.try(owner_of(context, question.turn_id))
  use approvers <- result.try(team_approvers.recipients(
    context.database,
    question,
    session,
  ))
  case list.contains(approvers, owner) {
    True -> Ok([])
    False ->
      named_approvers.names(context, approvers)
      |> result.replace_error(approvals.TryAgain)
  }
}

/// The person and the session of a turn.
pub fn owner_of(
  context: Context,
  turn_id: String,
) -> Result(#(String, String), approvals.Refusal) {
  use sessions <- result.try(
    turn_sessions.read(context.database, [turn_id])
    |> result.map_error(unavailable),
  )
  use session_id <- result.try(
    dict.get(sessions, turn_id)
    |> result.replace_error(approvals.UnknownRequest),
  )
  access.owner(context, session_id)
  |> result.map(fn(owner) { #(owner, session_id) })
  |> result.replace_error(approvals.TryAgain)
}

/// The arguments are the exact text that the yes is for, not JSON inside JSON.
pub fn to_json(card: Card) -> json.Json {
  let question = card.question
  let private = case card.private_review {
    True -> [#("private_review", json.bool(True))]
    False -> []
  }
  json.object([
    #("id", json.string(question.request_id)),
    #("tool", json.string(question.tool)),
    #("arguments", json.string(question.arguments)),
    #("action_digest", json.string(question.action_digest)),
    #("expires_at", json.string(question.expires_at)),
    #(
      "earlier_outcome_unknown",
      json.bool(card.earlier_calls == OutcomeUnknown),
    ),
    #("waits_for", json.array(card.waits_for, json.string)),
    ..private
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

/// The body has to name the action that the person saw by its digest.
pub fn answer(request: Request, context: Context, to: Answer) -> Response {
  answer_card(request, context, to, first_party: False)
}

/// Only a browser session acting as itself can supply a private review proof.
pub fn answer_card(
  request: Request,
  context: Context,
  to: Answer,
  first_party first_party: Bool,
) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use decision <- decode.field("decision", decode.string)
    use digest <- decode.field("action_digest", decode.string)
    use proof <- decode.optional_field(
      "review_proof",
      None,
      decode.optional(decode.string),
    )
    decode.success(#(decision, digest, proof))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(decision, digest, proof)) -> {
      let proof = case first_party {
        True -> proof
        False -> None
      }
      decide(context, to, decision, digest, proof)
    }
  }
}

/// Why an answer was not stored.
pub type Failure {
  Turn(sessions.Refusal)
  Question(approvals.Refusal)
}

fn decide(
  context: Context,
  to: Answer,
  decision: String,
  digest: String,
  proof: Option(String),
) -> Response {
  let chosen = case decision {
    "approve" -> Ok(#(approvals.Approve, "approved"))
    "deny" -> Ok(#(approvals.Deny, "denied"))
    _ -> Error(Nil)
  }
  case chosen {
    Error(Nil) -> reply.problem("invalid_body", 422)
    Ok(#(decision, state)) ->
      case settle_answer(context, to, decision, digest, proof) {
        Ok(effect) ->
          reply.ok(
            [#("state", json.string(state)), reply.replayed(effect)],
            200,
          )
        Error(Turn(refusal)) -> reply.refuse(refusal)
        Error(Question(refusal)) -> refused(refusal)
      }
  }
}

/// The answer of a person, from the web or from Mattermost. The answer and the
/// end of the wait are stored together. A repeat of an answer changes nothing
/// and gives `Ok(reply.Replayed)`.
pub fn settle(
  context: Context,
  to: Answer,
  decision: approvals.Decision,
  digest: String,
) -> Result(reply.Effect, Failure) {
  settle_answer(context, to, decision, digest, None)
}

fn settle_answer(
  context: Context,
  to: Answer,
  decision: approvals.Decision,
  digest: String,
  proof: Option(String),
) -> Result(reply.Effect, Failure) {
  let stored = {
    let refused = fn(refusal) { NotStored(Question(refusal)) }
    let failed = fn(failure) { refused(unavailable(failure)) }
    use tx <- storage.transaction(context.database, failed)
    // Serialize with a concurrent answer before reading a pending payload.
    use _ <- result.try(case decision, proof {
      approvals.Approve, Some(_) ->
        turn_sessions.lock_conversations(tx, [to.session_id])
        |> result.replace(Nil)
        |> result.map_error(failed)
      approvals.Deny, _ | approvals.Approve, None -> Ok(Nil)
    })
    use found <- result.try(
      approvals.find_question(tx, to.approval_id) |> result.map_error(refused),
    )
    use question <- result.try(case found {
      Some(question) if question.turn_id == to.turn_id -> Ok(question)
      _ -> Error(refused(approvals.UnknownRequest))
    })
    let turn = team_approvers.Turn(to.session_id, to.turn_id)
    use _ <- result.try(
      team_approvers.check_answer(tx, question, turn, to.person)
      |> result.map_error(refused),
    )
    let private =
      question.tool == keyed_prepared.tool
      && keyed_prepared.is_private(question.arguments)
    let proof = case decision, private {
      approvals.Approve, True -> proof
      approvals.Deny, _ | approvals.Approve, False -> None
    }
    use _ <- result.try(case proof {
      Some(_) ->
        keyed_private.check_approval(
          context,
          tx,
          question,
          to.session_id,
          to.person,
          digest,
        )
        |> result.map_error(refused)
      None -> Ok(Nil)
    })
    use _ <- result.try(
      sessions.wake_turn(tx, to.session_id, to.turn_id)
      |> result.map_error(fn(refusal) { NotStored(Turn(refusal)) }),
    )
    let decision = case proof {
      Some(proof) ->
        approvals.decide_reviewed_in(
          tx,
          to.approval_id,
          to.person,
          digest,
          proof,
        )
      None ->
        approvals.decide_in(tx, to.approval_id, to.person, digest, decision)
    }
    case decision {
      Ok(approvals.Done) -> Ok(Nil)
      // The turn may wait for another question by now: keep its wait.
      Ok(approvals.Repeated) -> Error(Replayed)
      Error(refusal) -> Error(NotStored(Question(refusal)))
    }
  }
  case stored {
    Ok(Nil) -> Ok(reply.Applied)
    Error(Replayed) -> Ok(reply.Replayed)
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
