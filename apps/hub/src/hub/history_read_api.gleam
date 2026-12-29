//// Routes of the engine that only read the journal of a turn.

import history
import hub/context.{type Context}
import hub/history_api
import hub/history_wire
import hub/reply
import hub/turn_access
import wisp.{type Request, type Response}

/// The whole journal, for an engine that takes the turn over.
pub fn read(request: Request, context: Context, turn_id: String) -> Response {
  use events <- events(request, context, turn_id)
  reply.ok([#("entries", history_wire.journal(events))], 200)
}

/// The tool results of the turn without their texts.
pub fn list_results(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use events <- events(request, context, turn_id)
  reply.ok([#("results", history_wire.results(events))], 200)
}

fn events(
  request: Request,
  context: Context,
  turn_id: String,
  next: fn(List(history.Recorded)) -> Response,
) -> Response {
  use _ <- turn_access.require_key(request)
  use _ <- turn_access.require_running(request, context, turn_id)
  case history.read_history(context.history, turn_id:) {
    Ok(events) -> next(events)
    Error(refusal) -> history_api.refuse(refusal)
  }
}
