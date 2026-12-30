//// The OTLP HTTP JSON envelope and span representation, independent of how
//// the hub obtains traces. IDs are hex and 64-bit numbers are strings.

import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp.{type Timestamp}

pub const internal = 1

pub const client = 3

const status_error = 2

pub type Attribute =
  #(String, Json)

pub type Span {
  Span(
    name: String,
    kind: Int,
    started: Timestamp,
    ended: Timestamp,
    attributes: List(Attribute),
    failed: Bool,
  )
}

pub fn body(spans: List(Json)) -> String {
  let scope =
    json.object([
      #("scope", json.object([#("name", json.string("kumonren"))])),
      #("spans", json.preprocessed_array(spans)),
    ])
  let resource =
    json.object([
      #("attributes", attributes([text("service.name", "kumonren-hub")])),
    ])
  json.object([
    #(
      "resourceSpans",
      json.preprocessed_array([
        json.object([
          #("resource", resource),
          #("scopeSpans", json.preprocessed_array([scope])),
        ]),
      ]),
    ),
  ])
  |> json.to_string
}

pub fn span(
  trace_id: String,
  id: String,
  parent: Option(String),
  span: Span,
) -> Json {
  let fields = [
    #("name", json.string(span.name)),
    #("kind", json.int(span.kind)),
    #("startTimeUnixNano", nanoseconds(span.started)),
    #("endTimeUnixNano", nanoseconds(span.ended)),
    #("attributes", attributes(span.attributes)),
  ]
  let fields = case span.failed {
    True ->
      list.append(fields, [
        #("status", json.object([#("code", json.int(status_error))])),
      ])
    False -> fields
  }
  let fields = case parent {
    Some(id) -> [#("parentSpanId", json.string(id)), ..fields]
    None -> fields
  }
  json.object([
    #("traceId", json.string(trace_id)),
    #("spanId", json.string(id)),
    ..fields
  ])
}

pub fn text(name: String, value: String) -> Attribute {
  #(name, json.object([#("stringValue", json.string(value))]))
}

pub fn number(name: String, value: Int) -> Attribute {
  #(name, json.object([#("intValue", json.string(int.to_string(value)))]))
}

fn attributes(attributes: List(Attribute)) -> Json {
  use #(name, value) <- json.array(attributes)
  json.object([#("key", json.string(name)), #("value", value)])
}

fn nanoseconds(time: Timestamp) -> Json {
  let #(seconds, nanoseconds) = timestamp.to_unix_seconds_and_nanoseconds(time)
  json.string(int.to_string(seconds * 1_000_000_000 + nanoseconds))
}
