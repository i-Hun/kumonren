//// Whether a person allowed the call that the gateway is about to send. The yes
//// is used up here and nowhere else.

import approvals
import gleam/result
import hub/access
import hub/context.{type Context}
import hub/held_call.{type Failure, Allowed, Call}
import hub/send_record
import identity
import mcp_calls
import mcp_hub.{type CallerRefusal}
import sessions

/// `True` once for each yes, when the turn may still work and the tool and its
/// arguments are those that the person saw.
pub fn approve(
  context: Context,
  token: String,
  reference: String,
  params: String,
) -> Result(Bool, CallerRefusal) {
  use grant <- result.try(
    identity.read_turn_token(context.turn_key, context.clock, token:)
    |> result.replace_error(mcp_hub.NotSignedIn),
  )
  case mcp_calls.read_params(params) {
    Error(Nil) -> Ok(False)
    Ok(#(id, arguments)) -> {
      use person <- result.try(
        access.owner(context, grant.session_id)
        |> result.replace_error(mcp_hub.Undecided),
      )
      let allowed =
        Allowed(request_id: send_record.request_id(grant.turn_id, id), person:)
      let call = Call(grant:, id:, tool: reference, arguments:)
      case held_call.begin(context, call, allowed) {
        Ok(Nil) -> Ok(True)
        Error(failure) -> refused(failure)
      }
    }
  }
}

fn refused(failure: Failure) -> Result(Bool, CallerRefusal) {
  case failure {
    held_call.Claim(refusal) if refusal == sessions.TryAgain ->
      Error(mcp_hub.Undecided)
    held_call.Claim(_) -> Error(mcp_hub.TurnOver)
    held_call.Stored(approvals.TryAgain) -> Error(mcp_hub.Undecided)
    held_call.Stored(approvals.Failed(detail:)) ->
      Error(mcp_hub.Broken("approvals: " <> detail))
    held_call.Stored(_) -> Ok(False)
  }
}
