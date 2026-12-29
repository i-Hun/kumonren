//// Slice: the record of a call that needs no yes. An engine that lost its
//// answer asks with the same id again and gets the record, never a second call.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/arguments
import mcp_calls/ports.{type Passage, type Records, type StoreError}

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
  records: Records,
  command: Command,
  session_id session_id: String,
  address address: Option(String),
  limit limit: Option(Int),
  place place: Option(String),
  plan plan: Option(String),
) -> Result(Earlier, StoreError) {
  let route = option.map(place, fingerprint)
  let start = record(command, session_id, address, limit, route, plan)
  use started <- result.try(records.start(start))
  case started {
    ports.StartedNow -> Ok(New)
    ports.NotStarted -> {
      use earlier <- result.try(find(records, command, plan, route))
      use <- bool.guard(earlier != New, Ok(earlier))
      use <- bool.guard(limit != None, Ok(TooMany))
      Error(ports.StoreDefect("a started call without a record"))
    }
  }
}

/// Keeps what a server answered to a call that a person allowed, for `may_open`.
pub fn keep_answer(
  records: Records,
  command: Command,
  session_id session_id: String,
  address address: Option(String),
  result result: String,
) -> Result(Nil, StoreError) {
  record(command, session_id, address, None, None, None)
  |> records.keep_answer(result)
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
) -> ports.Start {
  let Command(turn_id:, call_id:, tool:, ..) = command
  let session_id = case arguments.bring_address(command.arguments, address) {
    True -> None
    False -> Some(session_id)
  }
  let digest = binding(command, route, plan)
  ports.Start(turn_id:, call_id:, digest:, session_id:, tool:, address:, limit:)
}

fn binding(
  command: Command,
  route: Option(String),
  plan: Option(String),
) -> String {
  let action = action_digest(command.tool, command.arguments)
  case route, plan {
    None, _ -> action
    Some(route), None -> action <> ":" <> route
    Some(route), Some(id) -> action <> ":" <> route <> "/" <> id
  }
}

/// `LetThrough` once for a call that was written down.
pub fn allow(
  records: Records,
  command: Command,
  place: String,
  plan: Option(String),
) -> Result(Passage, StoreError) {
  records.allow(
    command.turn_id,
    command.call_id,
    binding(command, Some(fingerprint(place)), plan),
  )
}

fn fingerprint(place: String) -> String {
  crypto.hash(crypto.Sha256, <<place:utf8>>) |> bit_array.base16_encode
}

/// Writes nothing, so `New` permits no call.
pub fn find(
  records: Records,
  command: Command,
  plan: Option(String),
  route: Option(String),
) -> Result(Earlier, StoreError) {
  use record <- result.map(records.find(command.turn_id, command.call_id))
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

/// The size keeps two different pairs from giving the same text.
pub fn action_digest(tool: String, arguments: String) -> String {
  let size = bit_array.byte_size(<<tool:utf8>>)
  let text = int.to_string(size) <> ":" <> tool <> arguments
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
