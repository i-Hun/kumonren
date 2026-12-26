//// Where Microsoft sends what people write to the bot of Teams (ADR-0099). It
//// shows no session and no key: the token that the Bot Connector signs is what
//// lets it in. What it says is kept, and the poller of the bot handles it.

import gleam/http/request
import gleam/option
import gleam/string
import hub/context.{type Context}
import hub/reply
import mattermost
import wisp.{type Request, type Response}

/// Bytes of an activity: a long message, and its copy as HTML.
pub const body_limit = 1_000_000

pub fn receive(request: Request, context: Context) -> Response {
  case context.teams {
    option.None -> wisp.not_found()
    option.Some(take) -> {
      use body <- wisp.require_bit_array_body(request)
      let authorization =
        request.get_header(request, "authorization") |> option.from_result
      case take(authorization, body) {
        Ok(Nil) -> wisp.ok()
        Error(refused) -> {
          let #(status, word) = mattermost.teams_answer(refused)
          // What anyone can send says nothing to the operator.
          case status >= 500 {
            True -> wisp.log_warning("teams: " <> string.inspect(refused))
            False -> Nil
          }
          reply.problem(word, status)
        }
      }
    }
  }
}
