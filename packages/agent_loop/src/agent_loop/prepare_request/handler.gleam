//// Slice: the messages of the next model request. The hub plans the working
//// copy; when it is too long, the model retells the older steps first. No
//// model request is sent while the copy does not fit.

import agent_loop/ports.{type Message, type PortError, Denied, Unavailable, User}
import gleam/bit_array
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string

/// What the hub planned: messages that fit, or steps that have to be retold
/// first.
pub type Prepared(a) {
  Ready(request: a)
  /// `source` has to be retold within `tokens`; at most `bytes` of the text in
  /// a JSON message are kept. `through` names the part of the history.
  Summarize(through: Int, source: List(Message), tokens: Int, bytes: Int)
}

/// The hub, which plans and records, and the model, which retells.
pub type Ports(a) {
  Ports(
    /// `Denied("context_too_large")` when no summary can help.
    prepare: fn() -> Result(Prepared(a), PortError),
    /// A paid model request. `through` is new in every round, so the adapter
    /// builds its idempotency key from it.
    summarize: fn(Int, List(Message)) -> Result(String, PortError),
    record: fn(Int, String) -> Result(Nil, PortError),
  )
}

/// Every round covers more of the history, so this many mean a defect.
pub const round_limit = 8

/// The hub no longer asks for this summary: a person wanted it, and the model
/// gave no usable text. The turn goes on without it.
pub const summary_dropped = "summary_dropped"

/// Retells and records until the copy fits. `Denied` when it still does not fit
/// after `round_limit` rounds, or when the model gives an empty summary.
pub fn handle(ports: Ports(a)) -> Result(a, PortError) {
  prepare(ports, round_limit)
}

fn prepare(ports: Ports(a), rounds: Int) -> Result(a, PortError) {
  use prepared <- result.try(ports.prepare())
  case prepared {
    Ready(request) -> Ok(request)
    Summarize(..) if rounds == 0 -> Error(Denied("context_too_large"))
    Summarize(through:, source:, tokens:, bytes:) -> {
      let asked = list.append(source, [instruction(tokens)])
      case ports.summarize(through, asked) {
        Error(Denied(code)) if code == summary_dropped ->
          prepare(ports, rounds - 1)
        Error(Denied(..) as error) | Error(Unavailable as error) -> Error(error)
        Ok(text) -> {
          let summary = cut(text, bytes)
          case string.trim(summary) {
            "" -> Error(Denied("empty_summary"))
            _ -> {
              use Nil <- result.try(ports.record(through, summary))
              prepare(ports, rounds - 1)
            }
          }
        }
      }
    }
  }
}

/// The planner keeps little room for it: no longer than this.
pub fn instruction(tokens: Int) -> Message {
  User(
    "Retell the work above for yourself: facts, instructions, numbers, sources, decisions, open steps. "
    <> "Keep each restriction of the person word for word. "
    <> "Plain text, at most "
    <> int.to_string(tokens)
    <> " tokens. Call no tool.",
  )
}

/// The longest beginning that takes at most `bytes` in a JSON message.
fn cut(text: String, bytes: Int) -> String {
  case escaped_bytes(text) <= bytes {
    True -> text
    False ->
      string.to_graphemes(text)
      |> list.fold_until(#([], bytes), fn(state, character) {
        let #(kept, left) = state
        let left = left - escaped_bytes(character)
        case left >= 0 {
          True -> list.Continue(#([character, ..kept], left))
          False -> list.Stop(state)
        }
      })
      |> fn(state) { list.reverse(state.0) }
      |> string.concat
  }
}

fn escaped_bytes(text: String) -> Int {
  let quoted = json.to_string(json.string(text))
  bit_array.byte_size(bit_array.from_string(quoted)) - 2
}
