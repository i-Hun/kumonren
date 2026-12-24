//// May the turn of a message that an API key sent still begin.

import api_keys
import audit
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import sessions
import wisp

/// `False`: the key has ended and no work of the turn is recorded. A turn that
/// has begun goes on. An `Error` says that nobody knows now.
pub fn may_begin(context: Context, turn_id: String) -> Result(Bool, Nil) {
  use sender <- result.try(
    sessions.sender_key(context.db, turn_id:)
    |> result.map_error(fn(refusal) {
      wisp.log_warning("sender of a turn: " <> string.inspect(refusal))
    }),
  )
  case sender {
    None -> Ok(True)
    Some(key) -> {
      use begun <- result.try(has_begun(context, turn_id))
      case begun {
        True -> Ok(True)
        False -> works(context, key)
      }
    }
  }
}

/// Work is a model request with its reservation, or a read document. A claim
/// alone is none, however often it happened. Both are among the first events of
/// a turn.
fn has_begun(context: Context, turn_id: String) -> Result(Bool, Nil) {
  case audit.events_after(context.journal, turn_id:, after: 0) {
    Ok(page) ->
      Ok(
        list.any(page.events, fn(recorded) {
          recorded.event.kind == "usage.reserved"
          || recorded.event.kind == "tool.read"
        }),
      )
    Error(refusal) -> {
      wisp.log_warning("journal of a turn: " <> string.inspect(refusal))
      Error(Nil)
    }
  }
}

fn works(context: Context, key: String) -> Result(Bool, Nil) {
  case api_keys.working(context.keys, key) {
    Ok(_) -> Ok(True)
    Error(api_keys.NotFound) -> Ok(False)
    Error(api_keys.Invalid(_) as refusal)
    | Error(api_keys.TooMany(_) as refusal)
    | Error(api_keys.TryAgain as refusal)
    | Error(api_keys.Failed(_) as refusal) -> {
      wisp.log_warning("key of a turn: " <> string.inspect(refusal))
      Error(Nil)
    }
  }
}
