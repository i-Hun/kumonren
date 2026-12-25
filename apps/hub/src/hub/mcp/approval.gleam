//// Whether a person allowed the call that the gateway is about to send. The yes
//// is used up here and nowhere else.

import approvals
import gleam/bool
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/held_call.{type Call, type Failure, Allowed, Call}
import hub/mcp/caller
import hub/send_record
import identity
import mcp_calls
import mcp_hub.{type Approval, type CallerRefusal}
import sessions
import storage

/// The answers of `approvals` when there is no yes for this call.
const no_yes = [
  approvals.UnknownRequest,
  approvals.ApprovalStale,
  approvals.NotDecided,
  approvals.Denied,
  approvals.Cancelled,
  approvals.Expired,
  approvals.AlreadyUsed,
]

/// `approved` once for a call that a person allowed, with this tool and these
/// arguments, and once for a call that the hub wrote down, when nobody was asked
/// and the tool does not ask now.
pub fn approve(
  context: Context,
  token: String,
  reference: String,
  params: String,
  mode: mcp_hub.Mode,
) -> Result(Approval, CallerRefusal) {
  use grant <- result.try(
    identity.read_turn_token(context.turn_key, context.clock, token:)
    |> result.replace_error(mcp_hub.NotSignedIn),
  )
  case mcp_calls.read_params(params) {
    Error(mcp_calls.UnreadableCall(_)) -> Ok(mcp_hub.not_approved)
    Ok(#(id, arguments)) -> {
      let call = Call(grant:, id:, tool: reference, arguments:)
      let request_id = send_record.request_id(grant.turn_id, id)
      use question <- result.try(
        approvals.find_question(context.db, request_id)
        |> result.map_error(broken),
      )
      use <- bool.lazy_guard(question == None && mode == mcp_hub.allow, fn() {
        free(context, call)
      })
      use person <- result.try(
        access.owner(context, grant.session_id)
        |> result.replace_error(mcp_hub.Undecided),
      )
      case held_call.begin(context, call, Allowed(request_id:, person:)) {
        Ok(Nil) -> Ok(mcp_hub.approved)
        Error(failure) -> refused(failure)
      }
    }
  }
}

/// Lets a call through that `mcp_calls` wrote down and nobody was asked about.
/// `approved` once.
pub fn free(context: Context, call: Call) -> Result(Approval, CallerRefusal) {
  let turn_id = call.grant.turn_id
  use tx <- storage.transaction(context.db, fn(failure) {
    broken(send_record.unavailable(failure))
  })
  // Stop cannot pass between this lock and the record.
  use _ <- result.try(
    sessions.lock_claim(
      tx,
      call.grant.session_id,
      turn_id,
      call.grant.claim_number,
    )
    |> result.map_error(caller.claim_refused),
  )
  mcp_calls.allow_call(
    tx,
    turn_id:,
    call_id: call.id,
    tool: call.tool,
    arguments: call.arguments,
  )
  |> result.map(fn(passage) {
    case passage {
      mcp_calls.LetThrough -> mcp_hub.approved
      mcp_calls.HeldBack -> mcp_hub.not_approved
    }
  })
  |> result.map_error(fn(refusal) {
    case refusal {
      mcp_calls.TryAgain -> mcp_hub.Undecided
      mcp_calls.Broken(detail:) -> mcp_hub.Broken("mcp calls: " <> detail)
    }
  })
}

fn refused(failure: Failure) -> Result(Approval, CallerRefusal) {
  case failure {
    held_call.Claim(refusal) -> Error(caller.claim_refused(refusal))
    held_call.Stored(refusal) ->
      case list.contains(no_yes, refusal) {
        True -> Ok(mcp_hub.not_approved)
        False -> Error(broken(refusal))
      }
  }
}

fn broken(refusal: approvals.Refusal) -> CallerRefusal {
  use <- bool.guard(refusal == approvals.TryAgain, mcp_hub.Undecided)
  mcp_hub.Broken("approvals: " <> string.inspect(refusal))
}
