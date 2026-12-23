//// HTTP surface of the hub: which request goes where.

import gleam/http
import hub/context.{type Context}
import hub/engine_api
import hub/history_api
import hub/reply
import hub/sandbox_operations
import hub/session_api
import hub/turn_end
import hub/ui
import wisp.{type Request, type Response}

/// Bytes of a request of the user.
const body_limit = 200_000

/// Bytes of a request of the engine: messages with documents, or an answer.
const engine_body_limit = 1_000_000

/// Bytes of a list of events: the results of several calls at once.
const events_body_limit = 8_000_000

pub fn handle(request: Request, context: Context) -> Response {
  use <- wisp.log_request(request)
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, body_limit)
  case wisp.path_segments(request) {
    [] | ["login"] | ["ask"] | ["session", _] -> ui.handle(request, context)
    ["healthz"] -> wisp.ok()
    ["api", "v1", "sessions", session_id, "messages"] -> {
      use <- reply.require_token(request, context.access_token)
      use <- wisp.require_method(request, http.Post)
      session_api.accept_message(request, context, session_id)
    }
    ["api", "v1", "sessions", session_id] -> {
      use <- reply.require_token(request, context.access_token)
      use <- wisp.require_method(request, http.Get)
      session_api.read_session(context, session_id)
    }
    ["api", "v1", "sessions", session_id, "turns", turn_id, "stop"] -> {
      use <- reply.require_token(request, context.access_token)
      use <- wisp.require_method(request, http.Post)
      session_api.stop_turn(context, session_id, turn_id)
    }
    ["internal", "v1", "sandbox-operations", path]
      if path == "admit" || path == "finish"
    -> sandbox_operations.handle(request, context, path)
    ["internal", "v1", "turns", "claim"] -> {
      use <- reply.require_token(request, context.engine_token)
      use <- wisp.require_method(request, http.Post)
      engine_api.claim(request, context)
    }
    ["internal", "v1", "turns", turn_id, action] -> {
      use <- wisp.require_method(request, http.Post)
      let limit = case action {
        "events" -> events_body_limit
        _ -> engine_body_limit
      }
      let request = wisp.set_max_body_size(request, limit)
      case action {
        "model-calls" -> engine_api.model_call(request, context, turn_id)
        "tool-calls" -> engine_api.tool_call(request, context, turn_id)
        "events" -> history_api.record(request, context, turn_id)
        "steering" -> history_api.steering(request, context, turn_id)
        "history" -> history_api.read(request, context, turn_id)
        "context" -> history_api.prepare(request, context, turn_id)
        "list-results" -> history_api.list_results(request, context, turn_id)
        "read-result" -> history_api.read_result(request, context, turn_id)
        "edit-result" -> history_api.edit_result(request, context, turn_id)
        "renew" -> engine_api.renew(request, context, turn_id)
        "release" -> engine_api.release(request, context, turn_id)
        "finish" -> turn_end.finish(request, context, turn_id)
        "fail" -> turn_end.fail(request, context, turn_id)
        "stopped" -> turn_end.stopped(request, context, turn_id)
        _ -> wisp.not_found()
      }
    }
    _ -> wisp.not_found()
  }
}
