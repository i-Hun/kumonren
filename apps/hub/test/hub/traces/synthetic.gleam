//// Records of a turn that never ran, and a reader of the JSON of OTLP.

import audit
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp.{type Timestamp}
import history
import hub/traces/trace

pub const turn_id = "turn-1"

pub fn at(second: Int) -> Timestamp {
  timestamp.from_unix_seconds(1_700_000_000 + second)
}

pub fn event(
  second: Int,
  kind: String,
  facts: List(#(String, audit.Fact)),
) -> audit.Recorded {
  audit.Recorded(
    sequence: second + 1,
    event: audit.Event(turn_id:, kind:, facts: dict.from_list(facts)),
    created_at: at(second),
  )
}

pub fn opened() -> audit.Recorded {
  event(0, "turn.opened", [#("session_id", audit.Code("s-1"))])
}

pub fn reserved(second: Int, id: String) -> audit.Recorded {
  event(second, "usage.reserved", [
    #("request_id", audit.Code(id)),
    #("route", audit.Code("route-1")),
  ])
}

pub fn released(second: Int, id: String) -> audit.Recorded {
  event(second, "usage.released", [#("request_id", audit.Code(id))])
}

pub fn refused(second: Int, id: String) -> audit.Recorded {
  event(second, "usage.refused", [
    #("request_id", audit.Code(id)),
    #("code", audit.Code("http_401")),
  ])
}

pub fn answered(second: Int, id: String) -> audit.Recorded {
  event(second, "usage.settled", [
    #("request_id", audit.Code(id)),
    #("model_actual", audit.Code("model-a")),
    #("input_tokens", audit.Number(100)),
    #("output_tokens", audit.Number(10)),
    #("cost_micro", audit.Number(120)),
  ])
}

/// The person could read the reply to this request as it came.
pub fn shown(second: Int, id: String) -> audit.Recorded {
  event(second, "reply.text", [
    #("request_id", audit.Code(id)),
    #("text_part", audit.Number(1)),
  ])
}

/// The same money in the late series, which has numbers of its own.
pub fn late(second: Int, id: String) -> audit.Recorded {
  audit.Recorded(..answered(second, id), sequence: 1)
}

/// A reply of the model that calls `tool.ID` for each id.
pub fn called(text: String, ids: List(String)) -> history.Event {
  let calls =
    list.map(ids, fn(id) {
      history.ToolCall(id, "tool." <> id, "{\"of\":\"" <> id <> "\"}")
    })
  history.Said(history.ModelReply(text, "synthetic reasoning", calls))
}

pub fn result(id: String, content: String) -> history.Event {
  history.Said(history.ToolResult(id, content, None))
}

/// Event N of the history was recorded at second 100 + N.
pub fn build(
  journal: List(audit.Recorded),
  late: List(audit.Recorded),
  events: List(history.Event),
) -> Result(trace.Trace, trace.Problem) {
  let recorded =
    list.index_map(events, fn(event, index) {
      history.Recorded(index + 1, event)
    })
  let times =
    list.map(recorded, fn(item) { #(item.sequence, at(100 + item.sequence)) })
  trace.build(turn_id, journal, late, recorded, dict.from_list(times))
}

/// A span as a receiver reads it. A number in `attributes` has a `#`.
pub type Span {
  Span(
    trace_id: String,
    span_id: String,
    parent: Option(String),
    name: String,
    kind: Int,
    started: Int,
    ended: Int,
    attributes: Dict(String, String),
    status: Option(Int),
  )
}

/// The spans of one request, which must be from the hub.
pub fn spans(body: String) -> List(Span) {
  let scope = {
    use name <- decode.subfield(["scope", "name"], decode.string)
    use spans <- decode.field("spans", decode.list(span_decoder()))
    assert name == "kumonren"
    decode.success(spans)
  }
  let resource = {
    use attributes <- decode.subfield(
      ["resource", "attributes"],
      attributes_decoder(),
    )
    use scopes <- decode.field("scopeSpans", decode.list(scope))
    assert attributes == dict.from_list([#("service.name", "kumonren-hub")])
    decode.success(list.flatten(scopes))
  }
  let decoder = decode.at(["resourceSpans"], decode.list(resource))
  let assert Ok([spans]) = json.parse(body, decoder)
  spans
}

fn span_decoder() -> Decoder(Span) {
  use trace_id <- decode.field("traceId", decode.string)
  use span_id <- decode.field("spanId", decode.string)
  use parent <- decode.optional_field(
    "parentSpanId",
    None,
    decode.optional(decode.string),
  )
  use name <- decode.field("name", decode.string)
  use kind <- decode.field("kind", decode.int)
  use started <- decode.field("startTimeUnixNano", number_in_string())
  use ended <- decode.field("endTimeUnixNano", number_in_string())
  use attributes <- decode.field("attributes", attributes_decoder())
  use status <- decode.optional_field(
    "status",
    None,
    decode.at(["code"], decode.optional(decode.int)),
  )
  decode.success(Span(
    trace_id:,
    span_id:,
    parent:,
    name:,
    kind:,
    started:,
    ended:,
    attributes:,
    status:,
  ))
}

fn number_in_string() -> Decoder(Int) {
  use text <- decode.then(decode.string)
  case int.parse(text) {
    Ok(number) -> decode.success(number)
    Error(Nil) -> decode.failure(0, "a number in a string")
  }
}

fn attributes_decoder() -> Decoder(Dict(String, String)) {
  let value =
    decode.one_of(decode.at(["stringValue"], decode.string), [
      decode.at(["intValue"], number_in_string())
      |> decode.map(fn(number) { "#" <> int.to_string(number) }),
    ])
  let attribute = {
    use key <- decode.field("key", decode.string)
    use value <- decode.field("value", value)
    decode.success(#(key, value))
  }
  decode.list(attribute) |> decode.map(dict.from_list)
}

pub fn attribute(span: Span, name: String) -> Option(String) {
  dict.get(span.attributes, name) |> option.from_result
}

/// The role and the text of each message in an attribute.
pub fn messages(span: Span, name: String) -> List(#(String, String)) {
  let part = {
    use kind <- decode.field("type", decode.string)
    use content <- decode.field("content", decode.string)
    assert kind == "text"
    decode.success(content)
  }
  let message = {
    use role <- decode.field("role", decode.string)
    use parts <- decode.field("parts", decode.list(part))
    let assert [content] = parts
    decode.success(#(role, content))
  }
  let assert Some(text) = attribute(span, name)
  let assert Ok(messages) = json.parse(text, decode.list(message))
  messages
}
