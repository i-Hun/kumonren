//// Both receipt and publication of a consultation lock the target before the
//// parent's claim.

import agent_fence
import audit
import delegation
import gleam/bool
import gleam/dict
import gleam/result
import hub/consultation.{type Hop, type Selection}
import hub/context.{type Context}
import hub/purpose
import hub/reply
import hub/send_reply
import hub/split_guard
import pog
import sessions
import storage
import wisp.{type Response}

pub type Step {
  Asking
  Answering
}

type Failure {
  Stored(storage.Failure)
  Claim(sessions.Refusal)
  AccessLost
  Quarantined
  Retired
  OtherQuestion
  TooLate
  AdvisorChanged
}

/// Both receipt and publication lock the target before the parent's claim.
/// A crash after paid answer storage re-enters with the same id and digest.
pub fn run(
  context: Context,
  hop: Hop,
  id: String,
  digest: String,
  selection: Selection,
  step: Step,
  denied: String,
  next: fn() -> Response,
) -> Response {
  let parent = hop.parent
  let turn = parent.turn_id
  let address = hop.target.address
  let decision = {
    use transaction <- storage.transaction(context.database, Stored)
    use _ <- result.try(
      agent_fence.lock(transaction, address.scope, address.name)
      |> result.map_error(Stored),
    )
    use blocked <- result.try(
      agent_fence.blocked(transaction, address.scope, address.name)
      |> result.map_error(Stored),
    )
    use <- bool.guard(blocked, Error(Quarantined))
    use _ <- result.try(
      sessions.lock_claim(
        transaction,
        parent.session_id,
        turn,
        parent.claim_number,
      )
      |> result.map_error(Claim),
    )
    use <- bool.guard(
      step == Answering
        && !consultation.live_in_transaction(context, transaction, hop),
      Error(AccessLost),
    )
    use current <- result.try(
      case step {
        Asking -> consultation.current(transaction, hop.person, selection)
        Answering ->
          consultation.current_for_answer(transaction, hop.person, selection)
      }
      |> result.map_error(Claim),
    )
    use <- bool.guard(!current, Error(AdvisorChanged))
    use state <- result.try(case step {
      Asking -> {
        let scope = "person/" <> hop.person
        use pinned <- result.try(
          consultation.freeze(transaction, scope, id, selection)
          |> result.map_error(Claim),
        )
        use <- bool.guard(!pinned, Error(AdvisorChanged))
        use _ <- result.try(
          purpose.record(
            transaction,
            scope,
            consultation.kind(selection.mode),
            id,
            selection.choice,
          )
          |> result.map_error(Claim),
        )
        delegation.consult(
          transaction,
          turn,
          id,
          digest,
          consultation.seconds,
          address.scope <> "/" <> address.name,
        )
        |> result.map_error(Stored)
      }
      Answering ->
        delegation.consultation(transaction, turn, id, digest)
        |> result.map_error(Stored)
    })
    case state {
      delegation.Conflict -> Error(OtherQuestion)
      delegation.Expired -> Error(TooLate)
      delegation.Answered -> Ok(Nil)
      delegation.NewQuestion -> {
        use retired <- result.try(
          agent_fence.retired(transaction, address.scope, address.name)
          |> result.map_error(Stored),
        )
        use <- bool.guard(retired, Error(Retired))
        record(transaction, hop, id, "agent.asked")
      }
      delegation.Pending -> {
        use <- bool.guard(step != Answering, Ok(Nil))
        use changed <- result.try(
          delegation.answered(transaction, turn, id, digest)
          |> result.map_error(Stored),
        )
        use <- bool.guard(!changed, Error(TooLate))
        record(transaction, hop, id, "agent.answered")
      }
    }
  }
  case decision {
    Ok(Nil) -> next()
    Error(AccessLost) | Error(Quarantined) | Error(Retired) ->
      send_reply.done(denied)
    Error(OtherQuestion) -> reply.problem("idempotency_key_reused", 409)
    Error(AdvisorChanged) -> send_reply.done(consultation.advisor_unavailable)
    Error(TooLate) -> send_reply.done("no answer: consultation deadline passed")
    Error(Claim(refusal)) -> reply.refuse(refusal)
    Error(Stored(failure)) -> {
      split_guard.log(failure)
      reply.problem("try_again", 503)
    }
  }
}

fn record(
  transaction: pog.Connection,
  hop: Hop,
  id: String,
  kind: String,
) -> Result(Nil, Failure) {
  let facts =
    dict.from_list([
      #("request_id", audit.Code(id)),
      #("scope", audit.Code(hop.target.address.scope)),
      #("name", audit.Code(hop.target.address.name)),
      #("version", audit.Number(hop.target.version)),
    ])
  audit.record(transaction, audit.Event(hop.parent.turn_id, kind, facts))
  |> result.map_error(Stored)
}
