//// Public entry for the tool calls of turns as a list of steps shows them: which
//// there are, what became of them, and the start of their texts.

import gleam/list
import gleam/result
import history/turn_calls/postgres
import pog
import storage

/// A call without its texts. `number` counts the replies of the turn from 1,
/// `reply` is the event of the reply and `place` the place of the call in it.
/// `changed` is the event that last told something of the call.
pub type Call {
  Call(number: Int, reply: Int, place: Int, state: State, changed: Int)
}

pub type State {
  /// The result is the event `changed`.
  Returned
  Started
  /// It waits for a person and did nothing.
  Held
  /// Nothing is recorded after the reply.
  Unmarked
}

/// The first characters of a text, and how many it has.
pub type Cut =
  postgres.Cut

/// Every call of a turn in order. An unknown turn has none.
pub fn list(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(Call), storage.Failure) {
  use calls <- result.try(postgres.list(database, turn_id))
  use call <- list.try_map(calls)
  use state <- result.map(case call.mark {
    "tool_result" -> Ok(Returned)
    "call_started" -> Ok(Started)
    "call_held" -> Ok(Held)
    "" -> Ok(Unmarked)
    kind -> Error(storage.Defect("a call marked with " <> kind))
  })
  Call(call.number, call.reply, call.place, state, call.changed)
}

/// By `#(reply, place)` the name and the arguments of the calls of these
/// replies, each text cut to a number of characters.
pub const requests = postgres.requests

/// By the number of the event the text of these results, cut the same way.
pub const results = postgres.results

/// By turn id the number of calls. A turn without a reply is absent.
pub const count = postgres.count

/// By turn id the whole arguments of the calls of one tool that were answered
/// with exactly this text. A turn without one is absent.
pub const answered_with = postgres.answered_with
