//// Where the server of Mattermost posts the press of a button. It signs
//// nothing: the seal that the hub put into the button lets it in. What was
//// pressed is kept, and the poller of the bot handles it like a message.

import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context}
import hub/reply
import mattermost
import mattermost_press
import wisp.{type Request, type Response}

pub fn receive(request: Request, context: Context) -> Response {
  case context.presses {
    None -> wisp.not_found()
    Some(take) -> {
      use body <- wisp.require_bit_array_body(request)
      case take(body) {
        // The bot answers with a message, so the server has nothing to show.
        Ok(Nil) -> reply.ok([], 200)
        Error(mattermost_press.NotOurs) -> reply.problem("unauthorized", 401)
        Error(mattermost_press.NotKept(failure)) -> {
          wisp.log_warning("mattermost: a press: " <> string.inspect(failure))
          reply.problem("try_again", 503)
        }
        Error(mattermost_press.Unchecked(failure)) -> {
          wisp.log_warning(
            "mattermost: a press: " <> mattermost.api_failure_to_string(failure),
          )
          reply.problem("try_again", 503)
        }
      }
    }
  }
}
