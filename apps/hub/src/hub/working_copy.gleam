//// The answer of the hub to an engine that asks for its working copy.

import gleam/int
import gleam/json
import history
import hub/history_wire
import hub/reply
import wisp.{type Response}

pub fn response(
  prepared: history.Context,
  retry: Int,
  before_status: history.Context,
) -> Response {
  case prepared {
    history.Ready(messages:, ..) -> {
      let resume = case retry {
        0 -> []
        _ -> [#("retry", json.int(retry))]
      }
      reply.ok(
        [
          #("state", json.string("ready")),
          #("messages", history_wire.messages(messages)),
          #("status_line", json.bool(prepared != before_status)),
          ..resume
        ],
        200,
      )
    }
    history.Summarize(through:, source:, summary_tokens:, summary_bytes:) ->
      reply.ok(
        [
          #("state", json.string("summarize")),
          #("through", json.int(through)),
          #("source", history_wire.messages(source)),
          #("summary_tokens", json.int(summary_tokens)),
          #("summary_bytes", json.int(summary_bytes)),
        ],
        200,
      )
    history.TooLarge(tokens:, limit:, ..) -> too_large(tokens, limit)
  }
}

/// The request does not fit, even after all that the plan can leave out.
pub fn too_large(tokens: Int, limit: Int) -> Response {
  wisp.log_warning(
    "context too large: "
    <> int.to_string(tokens)
    <> " of "
    <> int.to_string(limit),
  )
  reply.problem("context_too_large", 409)
}
