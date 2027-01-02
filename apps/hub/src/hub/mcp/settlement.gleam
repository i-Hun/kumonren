//// Ends the yes of a held call of a server by what became of the call.

import approvals
import gleam/option.{None, Some}
import hub/context.{type Context}
import hub/held_call.{type Allowed, type Call}
import hub/reply
import hub/send_reply
import mcp_calls
import wisp.{type Response}

/// The record says whether the call was sent: the hub writes it before its yes
/// to the gateway. When it does not, the yes is used up now, so a late question
/// of the gateway gets a no.
pub fn settle(
  context: Context,
  call: Call,
  allowed: Allowed,
  outcome: mcp_calls.Outcome,
) -> Response {
  let finish = held_call.finish(context, call, allowed, _)
  let unsent = fn(text, otherwise) {
    unsent(context, call, allowed, text, otherwise)
  }
  case outcome {
    mcp_calls.Answered(text:) -> finish(Some(text))
    mcp_calls.AnsweredWithDiagnostic(stored:, display:) -> {
      held_call.keep_result(context, call, allowed, stored)
      send_reply.done_with_diagnostic(stored, display)
    }
    mcp_calls.Rejected(status:) -> finish(Some(send_reply.rejected(status)))
    mcp_calls.ServerUnauthorized -> finish(Some(send_reply.rejected(401)))
    mcp_calls.Failed -> {
      use <- unsent("not sent: the gateway failed")
      finish(None)
    }
    mcp_calls.NoAnswer -> {
      use <- unsent("not sent: the gateway gave no clear answer")
      finish(None)
    }
    // The same call was sent twice to us, and the other one got the yes.
    mcp_calls.Refused(code:) -> {
      use <- unsent("not sent: the hub refused it: " <> code)
      held_call.recorded(context, call, used_without_record)
    }
  }
}

/// Uses up the yes of a call that was not sent. `otherwise` answers when it is
/// used already.
fn unsent(
  context: Context,
  call: Call,
  allowed: Allowed,
  text: String,
  otherwise: fn() -> Response,
) -> Response {
  case held_call.close(context, call, allowed, text) {
    Ok(Nil) -> send_reply.done(text)
    Error(failure) if failure == held_call.Stored(approvals.AlreadyUsed) ->
      otherwise()
    Error(failure) -> held_call.not_begun(context, call, failure)
  }
}

fn used_without_record() -> Response {
  reply.defect("a used yes without a send record")
}
