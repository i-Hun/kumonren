//// A trace as the JSON of OTLP over HTTP. Pure, and the only file that knows
//// the attribute names: they follow the OpenTelemetry conventions for
//// generative AI, which still change, and what those lack is under `kumonren.`.
////
//// Ids are digests of our own ids, so a trace that is sent twice is the same
//// trace. They are hex, and 64-bit numbers are strings: the JSON of OTLP
//// differs here from the usual JSON of Protobuf.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/traces/settings.{type Texts, TextsLeftOut, TextsSent}
import hub/traces/trace.{type ModelCall, type ToolCall, type Trace}

/// The longest text of one message, argument or result, in characters.
const text_limit = 8192

const tool_name_limit = 64

/// Stands for a name that may be a text.
const other = "other"

const tool_name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.:/-"

const internal = 1

const client = 3

const status_error = 2

type Attribute =
  #(String, Json)

/// `failed` marks the span as an error.
type Span {
  Span(
    name: String,
    kind: Int,
    part: String,
    parent: List(String),
    started: Timestamp,
    ended: Timestamp,
    attributes: List(Attribute),
    failed: Bool,
  )
}

const root = "root"

pub fn body(turn: Trace, texts: Texts) -> String {
  let spans =
    [
      [turn_span(turn, texts)],
      list.map(turn.model_calls, model_span(_, texts)),
      list.map(turn.tool_calls, tool_span(_, texts)),
    ]
    |> list.flatten
    |> json.array(span(turn.turn_id, _))
  let scope =
    json.object([
      #("scope", json.object([#("name", json.string("kumonren"))])),
      #("spans", spans),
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

fn turn_span(turn: Trace, texts: Texts) -> Span {
  let #(input_tokens, output_tokens, cost_micro) = trace.totals(turn)
  let #(outcome, error) = case turn.outcome {
    trace.Done -> #("done", [])
    trace.Failed(code:) -> #("failed", [text("error.type", code)])
    trace.Stopped -> #("stopped", [])
  }
  let session = case turn.session_id {
    // The local user names their sessions, so the name could carry a text.
    Some(id) -> [text("gen_ai.conversation.id", digest(id, 16))]
    None -> []
  }
  Span(
    name: "invoke_agent",
    kind: internal,
    part: root,
    parent: [],
    started: turn.started,
    ended: turn.ended,
    attributes: list.flatten([
      [text("gen_ai.operation.name", "invoke_agent")],
      session,
      [
        text("kumonren.turn.id", turn.turn_id),
        text("kumonren.outcome", outcome),
        // Not `gen_ai.usage.*`: a backend that sums up spans would count the
        // tokens of the model requests twice.
        number("kumonren.turn.input_tokens", input_tokens),
        number("kumonren.turn.output_tokens", output_tokens),
        number("kumonren.turn.cost_micro", cost_micro),
      ],
      error,
      private(texts, fn() {
        [messages("gen_ai.input.messages", "user", turn.questions)]
      }),
    ]),
    failed: error != [],
  )
}

fn model_span(call: ModelCall, texts: Texts) -> Span {
  let #(outcome, usage, failed) = case call.outcome {
    trace.Answered(model:, input_tokens:, output_tokens:, cost_micro:) -> #(
      "answered",
      [
        text("gen_ai.response.model", model),
        number("gen_ai.usage.input_tokens", input_tokens),
        number("gen_ai.usage.output_tokens", output_tokens),
        number("kumonren.cost_micro", cost_micro),
      ],
      False,
    )
    trace.Released -> #("released", [], True)
    trace.UnknownPrice -> #("unknown", [], True)
  }
  Span(
    name: "chat " <> call.asked,
    kind: client,
    part: "model/" <> call.request_id,
    parent: [root],
    started: call.started,
    ended: call.ended,
    attributes: list.flatten([
      [
        text("gen_ai.operation.name", "chat"),
        text("gen_ai.request.model", call.asked),
        text("kumonren.outcome", outcome),
      ],
      usage,
      private(texts, fn() {
        case call.reply {
          Some(reply) -> [
            messages("gen_ai.output.messages", "assistant", [reply]),
          ]
          None -> []
        }
      }),
    ]),
    failed:,
  )
}

fn tool_span(call: ToolCall, texts: Texts) -> Span {
  let #(outcome, result, failed) = case call.outcome {
    trace.Returned(content:) -> #("returned", Some(content), False)
    trace.Skipped(content:) -> #("skipped", Some(content), False)
    trace.OutcomeUnknown -> #("unknown", None, True)
    trace.NotRun -> #("not_run", None, False)
  }
  let name = option.map(call.name, tool_name) |> option.unwrap(other)
  Span(
    name: "execute_tool " <> name,
    kind: internal,
    part: "tool/" <> int.to_string(call.reply) <> "/" <> call.call_id,
    parent: [root],
    started: call.started,
    ended: call.ended,
    attributes: list.flatten([
      [
        text("gen_ai.operation.name", "execute_tool"),
        text("gen_ai.tool.name", name),
        text("kumonren.outcome", outcome),
      ],
      private(texts, fn() {
        let arguments =
          text("gen_ai.tool.call.arguments", shortened(call.arguments))
        case result {
          Some(content) -> [
            arguments,
            text("gen_ai.tool.call.result", shortened(content)),
          ]
          None -> [arguments]
        }
      }),
    ]),
    failed:,
  )
}

/// The one place that lets a text of a person, a model or a tool out.
fn private(
  texts: Texts,
  attributes: fn() -> List(Attribute),
) -> List(Attribute) {
  case texts {
    TextsLeftOut -> []
    TextsSent -> attributes()
  }
}

/// Only a tool that exists starts, so its name is not a text of the model. The
/// names of MCP tools come from their servers.
fn tool_name(name: String) -> String {
  let plain =
    name != ""
    && string.length(name) <= tool_name_limit
    && list.all(string.to_graphemes(name), string.contains(
      tool_name_characters,
      _,
    ))
  case plain {
    True -> name
    False -> other
  }
}

fn shortened(text: String) -> String {
  string.slice(text, at_index: 0, length: text_limit)
}

fn messages(name: String, role: String, texts: List(String)) -> Attribute {
  json.array(texts, fn(content) {
    let part =
      json.object([
        #("type", json.string("text")),
        #("content", json.string(shortened(content))),
      ])
    json.object([
      #("role", json.string(role)),
      #("parts", json.preprocessed_array([part])),
    ])
  })
  |> json.to_string
  |> text(name, _)
}

fn text(name: String, value: String) -> Attribute {
  #(name, json.object([#("stringValue", json.string(value))]))
}

fn number(name: String, value: Int) -> Attribute {
  #(name, json.object([#("intValue", json.string(int.to_string(value)))]))
}

fn attributes(attributes: List(Attribute)) -> Json {
  use #(name, value) <- json.array(attributes)
  json.object([#("key", json.string(name)), #("value", value)])
}

fn span(turn_id: String, span: Span) -> Json {
  let id = fn(part) { json.string(digest(turn_id <> "/" <> part, 8)) }
  json.object(
    list.flatten([
      [
        #("traceId", json.string(digest(turn_id, 16))),
        #("spanId", id(span.part)),
      ],
      list.map(span.parent, fn(part) { #("parentSpanId", id(part)) }),
      [
        #("name", json.string(span.name)),
        #("kind", json.int(span.kind)),
        #("startTimeUnixNano", nanoseconds(span.started)),
        #("endTimeUnixNano", nanoseconds(span.ended)),
        #("attributes", attributes(span.attributes)),
      ],
      case span.failed {
        True -> [#("status", json.object([#("code", json.int(status_error))]))]
        False -> []
      },
    ]),
  )
}

/// The first bytes of the SHA-256 digest in lower-case hex.
fn digest(text: String, bytes: Int) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(at_index: 0, length: bytes * 2)
}

fn nanoseconds(time: Timestamp) -> Json {
  let #(seconds, nanoseconds) = timestamp.to_unix_seconds_and_nanoseconds(time)
  json.string(int.to_string(seconds * 1_000_000_000 + nanoseconds))
}
