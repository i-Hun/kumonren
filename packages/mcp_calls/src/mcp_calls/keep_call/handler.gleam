//// Slice: the record of a call that needs no yes. An engine that lost its
//// answer asks with the same id again and gets the record, never a second call.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/option.{None, Some}
import gleam/result
import gleam/string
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
}

/// Writes down a new call. Only after this it may be sent, once.
pub fn start(
  records: Records,
  command: Command,
) -> Result(Earlier, StoreError) {
  let Command(turn_id:, call_id:, ..) = command
  use started <- result.try(records.start(turn_id, call_id, digest(command)))
  case started {
    ports.StartedNow -> Ok(New)
    ports.StartedBefore -> {
      use earlier <- result.try(find(records, command))
      use <- bool.guard(earlier != New, Ok(earlier))
      Error(ports.StoreDefect("a started call without a record"))
    }
  }
}

/// `LetThrough` once for a call that was written down.
pub fn allow(
  records: Records,
  command: Command,
) -> Result(Passage, StoreError) {
  records.allow(command.turn_id, command.call_id, digest(command))
}

/// Writes nothing, so `New` permits no call.
pub fn find(records: Records, command: Command) -> Result(Earlier, StoreError) {
  let digest = digest(command)
  use record <- result.map(records.find(command.turn_id, command.call_id))
  case record {
    None -> New
    Some(record) if record.digest != digest -> Reused
    Some(ports.Record(result: Some(result), ..)) -> Finished(result)
    Some(ports.Record(result: None, ..)) -> Unfinished
  }
}

/// The size keeps two different pairs from giving the same text.
fn digest(command: Command) -> String {
  let size = bit_array.byte_size(<<command.tool:utf8>>)
  let text = int.to_string(size) <> ":" <> command.tool <> command.arguments
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
