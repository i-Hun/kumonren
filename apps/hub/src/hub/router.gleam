//// HTTP surface of the hub: which request goes where.

import gleam/http
import hub/context.{type Context}
import hub/engine_api
import hub/reply
import hub/session_api
import hub/ui
import wisp.{type Request, type Response}

/// Bytes of a request of the user.
const body_limit = 200_000

/// Bytes of a request of the engine: messages with documents, or an answer.
const engine_body_limit = 1_000_000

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
    ["internal", "v1", "turns", "claim"] -> {
      use <- reply.require_token(request, context.engine_token)
      use <- wisp.require_method(request, http.Post)
      engine_api.claim(request, context)
    }
    ["internal", "v1", "turns", turn_id, action] -> {
      use <- wisp.require_method(request, http.Post)
      let request = wisp.set_max_body_size(request, engine_body_limit)
      case action {
        "model-calls" -> engine_api.model_call(request, context, turn_id)
        "tool-calls" -> engine_api.tool_call(request, context, turn_id)
        "renew" -> engine_api.renew(request, context, turn_id)
        "finish" -> engine_api.finish(request, context, turn_id)
        "fail" -> engine_api.fail(request, context, turn_id)
        "stopped" -> engine_api.stopped(request, context, turn_id)
        _ -> wisp.not_found()
      }
    }
    _ -> wisp.not_found()
  }
}
