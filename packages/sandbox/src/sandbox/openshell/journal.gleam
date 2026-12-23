//// `GetSandboxLogs` of `proto/openshell.proto`, version 0.1.11: the last 2000
//// lines about a sandbox, which the gateway keeps in memory. Pure.

import gleam/bit_array
import gleam/list
import gleam/result
import gleam/string
import sandbox/domain.{type Denial, Denial}
import sandbox/openshell/wire.{type Fields}

const second = 1_000_000_000

/// `google.protobuf.Timestamp`.
pub fn time(at: Int) -> BitArray {
  wire.message([wire.number(1, at / second), wire.number(2, at % second)])
}

/// Keeps the refused connections and requests of the answer.
pub fn denials(answer: Fields) -> Result(List(Denial), Nil) {
  wire.get_all(answer, 1)
  |> list.try_map(wire.read)
  |> result.map(list.filter_map(_, denial))
}

/// Security events have a level of their own and begin with their kind, such as
/// `NET:OPEN [MED] DENIED /usr/bin/curl(64) -> example.com:443 [...]`.
fn denial(line: Fields) -> Result(Denial, Nil) {
  use text <- result.try(bit_array.to_string(wire.get_bytes(line, 5)))
  let network =
    string.starts_with(text, "NET:") || string.starts_with(text, "HTTP:")
  let refused =
    string.contains(text, "] DENIED") || string.contains(text, "] BLOCKED")
  use time <- result.try(wire.read(wire.get_bytes(line, 102)))
  case wire.get_bytes(line, 3) == <<"OCSF":utf8>> && network && refused {
    True ->
      Ok(Denial(
        at: wire.get_number(time, 1) * second + wire.get_number(time, 2),
        // One denial is one line of the log, whatever its host is called.
        text: string.replace(text, "\n", " "),
      ))
    False -> Error(Nil)
  }
}
