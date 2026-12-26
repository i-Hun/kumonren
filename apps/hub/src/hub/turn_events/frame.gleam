//// How one event of a turn looks in the event stream.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/string_tree
import gleam/time/calendar
import gleam/time/timestamp
import hub/reply_text
import mist

/// How soon a dropped client is asked to reconnect.
pub const reconnect_milliseconds = 2000

/// Texts of the parts of a page by their number.
pub type Texts =
  Dict(Int, String)

/// One event as SSE: its number for `Last-Event-ID`, the event as JSON.
pub fn event(recorded: audit.Recorded, texts: Texts) -> mist.SSEEvent {
  mist.event(string_tree.from_string(payload(recorded, texts)))
  |> mist.event_id(int.to_string(recorded.sequence))
  |> mist.event_retry(reconnect_milliseconds)
}

/// The data of one event: the number, its kind, its facts and the time. A part
/// of a reply also has its `text`, null when the text was deleted.
pub fn payload(recorded: audit.Recorded, texts: Texts) -> String {
  let audit.Recorded(
    sequence:,
    event: audit.Event(turn_id:, kind:, facts:),
    created_at:,
  ) = recorded
  let text = case kind == reply_text.kind {
    False -> []
    True -> {
      let text = {
        use number <- option.then(part_number(recorded))
        dict.get(texts, number) |> option.from_result
      }
      [#("text", json.nullable(text, json.string))]
    }
  }
  json.object([
    #("sequence", json.int(sequence)),
    #("turn_id", json.string(turn_id)),
    #("kind", json.string(kind)),
    #("facts", facts_json(facts)),
    #(
      "created_at",
      json.string(timestamp.to_rfc3339(created_at, calendar.utc_offset)),
    ),
    ..text
  ])
  |> json.to_string
}

fn facts_json(facts: Dict(String, audit.Fact)) -> json.Json {
  facts
  |> dict.to_list
  |> list.sort(fn(left, right) { string.compare(left.0, right.0) })
  |> list.map(fn(pair) { #(pair.0, fact_json(pair.1)) })
  |> json.object
}

fn fact_json(fact: audit.Fact) -> json.Json {
  case fact {
    audit.Number(value) -> json.int(value)
    audit.Code(value) -> json.string(value)
  }
}

/// The number of the part of a reply that an event announces.
pub fn part_number(recorded: audit.Recorded) -> Option(Int) {
  let audit.Event(kind:, facts:, ..) = recorded.event
  use <- bool.guard(kind != reply_text.kind, None)
  case dict.get(facts, reply_text.part_fact) {
    Ok(audit.Number(number)) -> Some(number)
    Ok(audit.Code(_)) | Error(Nil) -> None
  }
}
