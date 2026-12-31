//// `GetSandboxLogs` of `proto/openshell.proto`, version 0.1.11: the last 2000
//// lines about a sandbox, which the gateway keeps in memory. Pure.

import gleam/bit_array
import gleam/list
import gleam/result
import gleam/string
import protobuf.{type Fields, type Malformed} as wire
import sandbox/domain.{type Decision, Decision}

const second = 1_000_000_000

/// `google.protobuf.Timestamp`.
pub fn time(at: Int) -> BitArray {
  wire.message([wire.number(1, at / second), wire.number(2, at % second)])
}

/// Keeps the connections and requests of the answer that were let through or
/// refused.
pub fn decisions(answer: Fields) -> Result(List(Decision), Malformed) {
  wire.get_all(answer, 1)
  |> list.try_map(wire.read)
  |> result.map(list.filter_map(_, decision))
}

/// Why a line of the log tells of no decision.
type NotDecision {
  NotText
  WithoutTime(Malformed)
  AnotherEvent
}

/// Security events have a level of their own and begin with their kind, such as
/// `NET:OPEN [MED] DENIED /usr/bin/curl(64) -> example.com:443 [...]`.
fn decision(line: Fields) -> Result(Decision, NotDecision) {
  use text <- result.try(
    bit_array.to_string(wire.get_bytes(line, 5))
    |> result.replace_error(NotText),
  )
  let network =
    string.starts_with(text, "NET:") || string.starts_with(text, "HTTP:")
  // A refusal wins, whatever else the line repeats.
  let refused =
    string.contains(text, "] DENIED") || string.contains(text, "] BLOCKED")
  let decided = refused || string.contains(text, "] ALLOWED")
  use time <- result.try(
    wire.read(wire.get_bytes(line, 102)) |> result.map_error(WithoutTime),
  )
  case wire.get_bytes(line, 3) == <<"OCSF":utf8>> && network && decided {
    True ->
      Ok(Decision(
        at: wire.get_number(time, 1) * second + wire.get_number(time, 2),
        // One decision is one line of the log, whatever its host is called.
        text: string.replace(text, "\n", " "),
        refused:,
      ))
    False -> Error(AnotherEvent)
  }
}

/// `ExecSandboxEvent`: keeps what goes to standard output.
pub fn printed(before: BitArray, event: BitArray) -> BitArray {
  let output = {
    use fields <- result.try(wire.read(event))
    wire.read(wire.get_bytes(fields, 1))
  }
  case output {
    Ok(output) -> bit_array.append(before, wire.get_bytes(output, 1))
    Error(_) -> before
  }
}
