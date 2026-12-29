//// A search is for the person speaking to their own agent. A program, a
//// task on a team board and a scheduled run must not borrow that right.

import gleam/option.{None}
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/personal_tools
import hub/reply
import hub/send_reply
import hub/session_search
import hub/turn_access
import wisp.{type Response}

pub fn run(context: Context, call: Call, denied: fn() -> Response) -> Response {
  let grant = call.grant
  use right <- turn_access.require_claim(context, grant)
  case
    personal_tools.interactive(
      context,
      grant.session_id,
      grant.turn_id,
      grant.written_agent != None,
    )
  {
    Error(_) -> reply.problem("try_again", 503)
    Ok(False) -> denied()
    Ok(True) ->
      case session_search.for_agent(context, right, call.arguments) {
        Ok(matches) -> send_reply.done(matches)
        Error(session_search.InvalidQuery) ->
          reply.problem("invalid_query", 422)
        Error(session_search.Unavailable) -> reply.problem("try_again", 503)
      }
  }
}
