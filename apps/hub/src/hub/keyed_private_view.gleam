//// Only the browser approval route calls this view, with the caller's real
//// identity rather than a program key or a lead acting as a key.

import approvals
import gleam/bool
import gleam/json
import gleam/option
import gleam/result
import hub/approval_api.{type Answer}
import hub/context.{type Context}
import hub/keyed_prepared
import hub/keyed_private
import hub/reply
import sessions
import wisp.{type Response}

pub fn show(context: Context, to: Answer) -> Response {
  case live_review(context, to) {
    Ok(#(question, review)) ->
      reply.ok(
        [
          #("body", json.string(review.body)),
          #("review_proof", json.string(review.proof)),
          #("action_digest", json.string(question.action_digest)),
        ],
        200,
      )
    Error(approvals.NotAnApprover) -> reply.problem("not_an_approver", 403)
    Error(approvals.UnknownRequest) -> reply.problem("unknown_approval", 404)
    Error(approvals.TryAgain) -> reply.problem("try_again", 503)
    Error(approvals.Failed(_))
    | Error(approvals.Invalid(_))
    | Error(approvals.DeniedByMode)
    | Error(approvals.RequestIdReused)
    | Error(approvals.ApprovalStale)
    | Error(approvals.Cancelled)
    | Error(approvals.AlreadyUsed)
    | Error(approvals.AlreadyDecided)
    | Error(approvals.Expired)
    | Error(approvals.NotDecided)
    | Error(approvals.Denied) -> reply.problem("try_again", 503)
  }
}

fn live_review(
  context: Context,
  to: Answer,
) -> Result(#(approvals.Question, keyed_private.Review), approvals.Refusal) {
  use #(owner, session) <- result.try(approval_api.owner_of(context, to.turn_id))
  use <- bool.guard(session != to.session_id, Error(approvals.UnknownRequest))
  use <- bool.guard(owner != to.person, Error(approvals.NotAnApprover))
  use q <- result.try(
    approvals.find_question(context.database, to.approval_id)
    |> result.try(option.to_result(_, approvals.UnknownRequest)),
  )
  use <- bool.guard(
    q.turn_id != to.turn_id
      || q.tool != keyed_prepared.tool
      || q.state != approvals.Open
      || !keyed_prepared.is_private(q.arguments),
    Error(approvals.UnknownRequest),
  )
  use _ <- result.try(case sessions.read_turn(context.database, to.turn_id) {
    Ok(sessions.Running) | Ok(sessions.Waiting) -> Ok(Nil)
    Ok(sessions.Stopping)
    | Ok(sessions.Stopped)
    | Ok(sessions.Done(..))
    | Ok(sessions.Failed(_)) -> Error(approvals.UnknownRequest)
    Error(_) -> Error(approvals.TryAgain)
  })
  use review <- result.map(keyed_private.review(context, q, owner))
  #(q, review)
}
