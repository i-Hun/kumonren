//// `GetSandboxLogs` of `proto/openshell.proto`, version 0.1.11: the last 2000
//// lines about a sandbox, which the gateway keeps in memory. Pure.

import gleam/bit_array
import gleam/list
import gleam/result
import gleam/string
import protobuf.{type Fields, type Malformed} as wire
import sandbox/domain.{type Denial, Denial}

const second = 1_000_000_000

/// `google.protobuf.Timestamp`.
pub fn time(at: Int) -> BitArray {
  wire.message([wire.number(1, at / second), wire.number(2, at % second)])
}

/// Keeps the refused connections and requests of the answer.
pub fn denials(answer: Fields) -> Result(List(Denial), Malformed) {
  wire.get_all(answer, 1)
  |> list.try_map(wire.read)
  |> result.map(list.filter_map(_, denial))
}

/// Why a line of the log tells of no refusal.
type NotDenial {
  NotText
  WithoutTime(Malformed)
  AnotherEvent
}

/// Security events have a level of their own and begin with their kind, such as
/// `NET:OPEN [MED] DENIED /usr/bin/curl(64) -> example.com:443 [...]`.
fn denial(line: Fields) -> Result(Denial, NotDenial) {
  use text <- result.try(
    bit_array.to_string(wire.get_bytes(line, 5))
    |> result.replace_error(NotText),
  )
  let network =
    string.starts_with(text, "NET:") || string.starts_with(text, "HTTP:")
  let refused =
    string.contains(text, "] DENIED") || string.contains(text, "] BLOCKED")
  use time <- result.try(
    wire.read(wire.get_bytes(line, 102)) |> result.map_error(WithoutTime),
  )
  case wire.get_bytes(line, 3) == <<"OCSF":utf8>> && network && refused {
    True ->
      Ok(Denial(
        at: wire.get_number(time, 1) * second + wire.get_number(time, 2),
        // One denial is one line of the log, whatever its host is called.
        text: string.replace(text, "\n", " "),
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
