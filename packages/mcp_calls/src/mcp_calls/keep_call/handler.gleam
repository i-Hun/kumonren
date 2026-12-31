//// Slice: the record of a call that needs no yes. An engine that lost its
//// answer asks with the same id again and gets the record, never a second call.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_calls/arguments
import mcp_calls/keep_call/digest
import mcp_calls/keep_call/postgres.{type Passage}
import mcp_calls/store_error.{type StoreError}
import pog.{type Connection} as _

/// The call and its exact arguments: the record keeps only a digest of them.
pub type Command {
  Command(turn_id: String, call_id: String, tool: String, arguments: String)
}

/// What the record says about this call id.
pub type Earlier {
  New
  Finished(result: String)
  /// Started before, and nobody knows what became of it.
  Unfinished
  /// The id belongs to a call of another tool or with other arguments.
  Reused
  /// The turn has made as many calls of this tool as it may. Nothing was written.
  TooMany
}

/// Writes down a new call. Only after this it may be sent, once.
pub fn start(
  database: Connection,
  command: Command,
  session_id session_id: String,
  address address: Option(String),
  limit limit: Option(Int),
  place place: Option(String),
  plan plan: Option(String),
) -> Result(Earlier, StoreError) {
  let route = option.map(place, digest.route)
  let start = record(command, session_id, address, limit, route, plan)
  use started <- result.try(postgres.start(database, start))
  case started {
    postgres.StartedNow -> Ok(New)
    postgres.NotStarted -> {
      use earlier <- result.try(find(database, command, plan, route))
      use <- bool.guard(earlier != New, Ok(earlier))
      use <- bool.guard(limit != None, Ok(TooMany))
      Error(store_error.StoreDefect("a started call without a record"))
    }
  }
}

/// Keeps what a server answered to a call that a person allowed, for `may_open`.
pub fn keep_answer(
  database: Connection,
  command: Command,
  session_id session_id: String,
  address address: Option(String),
  result result: String,
) -> Result(Nil, StoreError) {
  record(command, session_id, address, None, None, None)
  |> postgres.keep_answer(database, _, result)
}

/// A server may repeat in its answer what the model wrote, and then it has not
/// shown it. So the answer to a call that brings an address belongs to no session.
fn record(
  command: Command,
  session_id: String,
  address: Option(String),
  limit: Option(Int),
  route: Option(String),
  plan: Option(String),
) -> postgres.Start {
  let Command(turn_id:, call_id:, tool:, ..) = command
  let session_id = case arguments.bring_address(command.arguments, address) {
    True -> None
    False -> Some(session_id)
  }
  let digest = binding(command, route, plan)
  postgres.Start(
    turn_id:,
    call_id:,
    digest:,
    session_id:,
    tool:,
    address:,
    limit:,
  )
}

fn binding(
  command: Command,
  route: Option(String),
  plan: Option(String),
) -> String {
  let action = digest.action(command.tool, command.arguments)
  case route, plan {
    None, _ -> action
    Some(route), None -> action <> ":" <> route
    Some(route), Some(id) -> action <> ":" <> route <> "/" <> id
  }
}

/// `LetThrough` once for a call that was written down.
pub fn allow(
  database: Connection,
  command: Command,
  place: String,
  plan: Option(String),
) -> Result(Passage, StoreError) {
  postgres.allow(
    database,
    command.turn_id,
    command.call_id,
    binding(command, Some(digest.route(place)), plan),
  )
}

/// Writes nothing, so `New` permits no call.
pub fn find(
  database: Connection,
  command: Command,
  plan: Option(String),
  route: Option(String),
) -> Result(Earlier, StoreError) {
  use record <- result.map(postgres.find(
    database,
    command.turn_id,
    command.call_id,
  ))
  case record {
    None -> New
    Some(record) -> {
      use <- bool.guard(plan != None && route == None, Reused)
      use <- bool.guard(record.digest != binding(command, route, plan), Reused)
      case record.result {
        Some(result) -> Finished(result)
        None -> Unfinished
      }
    }
  }
}
