//// Entries of the action log as the JSON of OTLP over HTTP for logs. Pure.
//// The body of a record is the name of the action, the rest are attributes
//// under `kumonren.audit.`. An entry holds codes and numbers, never a text of a
//// person. 64-bit numbers are strings: the JSON of OTLP differs here.

import audit
import gleam/dict
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/action_log

/// The severity `INFO`.
const information = 9

pub fn body(entries: List(audit.RecordedAction)) -> String {
  let scope =
    json.object([
      #("scope", json.object([#("name", json.string("kumonren.audit"))])),
      #("logRecords", json.array(entries, record)),
    ])
  let resource =
    json.object([
      #("attributes", attributes([text("service.name", "kumonren-hub")])),
    ])
  json.object([
    #(
      "resourceLogs",
      json.preprocessed_array([
        json.object([
          #("resource", resource),
          #("scopeLogs", json.preprocessed_array([scope])),
        ]),
      ]),
    ),
  ])
  |> json.to_string
}

fn record(recorded: audit.RecordedAction) -> Json {
  let audit.RecordedAction(id:, action:, created_at:) = recorded
  let on_behalf_of = case action.on_behalf_of {
    Some(person) -> [text("kumonren.audit.on_behalf_of", person)]
    None -> []
  }
  let facts =
    dict.to_list(action.facts)
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
    |> list.map(fn(fact) {
      let name = "kumonren.audit.fact." <> fact.0
      case fact.1 {
        audit.Number(value) -> number(name, value)
        audit.Code(value) -> text(name, value)
      }
    })
  json.object([
    #("timeUnixNano", nanoseconds(created_at)),
    #("observedTimeUnixNano", nanoseconds(created_at)),
    #("severityNumber", json.int(information)),
    #("severityText", json.string("INFO")),
    #("body", json.object([#("stringValue", json.string(action.name))])),
    #(
      "attributes",
      attributes(
        list.flatten([
          [
            // A receiver drops a repeat by this number.
            number("kumonren.audit.id", id),
            text("kumonren.audit.actor", action_log.actor(action.actor)),
          ],
          on_behalf_of,
          [
            text("kumonren.audit.target", action.target),
            text("kumonren.audit.outcome", action_log.outcome(action.outcome)),
          ],
          facts,
        ]),
      ),
    ),
  ])
}

fn nanoseconds(time: Timestamp) -> Json {
  let #(seconds, rest) = timestamp.to_unix_seconds_and_nanoseconds(time)
  json.string(int.to_string(seconds * 1_000_000_000 + rest))
}

fn text(name: String, value: String) -> #(String, Json) {
  #(name, json.object([#("stringValue", json.string(value))]))
}

fn number(name: String, value: Int) -> #(String, Json) {
  #(name, json.object([#("intValue", json.string(int.to_string(value)))]))
}

fn attributes(attributes: List(#(String, Json))) -> Json {
  use #(name, value) <- json.array(attributes)
  json.object([#("key", json.string(name)), #("value", value)])
}
