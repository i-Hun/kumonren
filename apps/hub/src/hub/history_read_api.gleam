//// Routes of the engine that only read the journal of a turn.

import history
import hub/context.{type Context}
import hub/earlier_results
import hub/history_api
import hub/history_wire
import hub/reply
import hub/turn_access
import wisp.{type Request, type Response}

/// The whole journal, for the engine holding the claim, including shared turns.
pub fn read(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_key(request)
  use _ <- turn_access.require_running_or_shared(request, context, turn_id)
  use events <- events(context, turn_id)
  reply.ok([#("entries", history_wire.journal(events))], 200)
}

/// The tool results of the turn, and the server results of earlier turns,
/// without their texts.
pub fn list_results(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- turn_access.require_key(request)
  use grant <- turn_access.require_running(request, context, turn_id)
  use events <- events(context, turn_id)
  case earlier_results.list(context, grant) {
    Ok(earlier) -> {
      let listed =
        earlier_results.within_event(earlier, history_wire.listed(events))
      reply.ok([#("results", history_wire.results(listed))], 200)
    }
    Error(refusal) -> history_api.refuse(refusal)
  }
}

fn events(
  context: Context,
  turn_id: String,
  next: fn(List(history.Recorded)) -> Response,
) -> Response {
  case history.read_history(context.history, turn_id:) {
    Ok(events) -> next(events)
    Error(refusal) -> history_api.refuse(refusal)
  }
}
