//// A trace as the JSON of OTLP over HTTP. Pure, and the only file that knows
//// the attribute names: they follow the OpenTelemetry conventions for
//// generative AI, which still change, and what those lack is under `kumonren.`.
////
//// Ids are digests of our own ids, so a trace that is sent twice is the same
//// trace.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/trace_wire.{type Attribute, type Span, Span} as wire
import hub/traces/settings.{type Texts, TextsLeftOut, TextsSent}
import hub/traces/trace.{type ModelCall, type ToolCall, type Trace}

/// The longest text of one message, argument or result, in characters.
const text_limit = 8192

const tool_name_limit = 64

/// Stands for a name that may be a text.
const other = "other"

const tool_name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.:/-"

const root = "root"

pub fn body(turn: Trace, texts: Texts) -> String {
  let trace_id = digest(turn.turn_id, 16)
  let root_id = span_id(turn.turn_id, root)
  let parent = Some(root_id)
  let models =
    list.map(turn.model_calls, fn(call) {
      let id = span_id(turn.turn_id, "model/" <> call.request_id)
      wire.span(trace_id, id, parent, model_span(call, texts))
    })
  let tools =
    list.map(turn.tool_calls, fn(call) {
      let id =
        span_id(
          turn.turn_id,
          "tool/" <> int.to_string(call.reply) <> "/" <> call.call_id,
        )
      wire.span(trace_id, id, parent, tool_span(call, texts))
    })
  let turn = wire.span(trace_id, root_id, None, turn_span(turn, texts))
  wire.body([turn, ..list.append(models, tools)])
}

fn turn_span(turn: Trace, texts: Texts) -> Span {
  let #(input_tokens, output_tokens, cost_micro) = trace.totals(turn)
  let #(outcome, error) = case turn.outcome {
    trace.Done -> #("done", [])
    trace.Failed(code:) -> #("failed", [wire.text("error.type", code)])
    trace.Stopped -> #("stopped", [])
  }
  let session = case turn.session_id {
    // The local user names their sessions, so the name could carry a text.
    Some(id) -> [wire.text("gen_ai.conversation.id", digest(id, 16))]
    None -> []
  }
  Span(
    name: "invoke_agent",
    kind: wire.internal,
    started: turn.started,
    ended: turn.ended,
    attributes: list.flatten([
      [wire.text("gen_ai.operation.name", "invoke_agent")],
      session,
      [
        wire.text("kumonren.turn.id", turn.turn_id),
        wire.text("kumonren.outcome", outcome),
        // Not `gen_ai.usage.*`: a backend that sums up spans would count the
        // tokens of the model requests twice.
        wire.number("kumonren.turn.input_tokens", input_tokens),
        wire.number("kumonren.turn.output_tokens", output_tokens),
        wire.number("kumonren.turn.cost_micro", cost_micro),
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
        wire.text("gen_ai.response.model", model),
        wire.number("gen_ai.usage.input_tokens", input_tokens),
        wire.number("gen_ai.usage.output_tokens", output_tokens),
        wire.number("kumonren.cost_micro", cost_micro),
      ],
      False,
    )
    trace.Released -> #("released", [], True)
    trace.UnknownPrice -> #("unknown", [], True)
  }
  Span(
    name: "chat " <> call.asked,
    kind: wire.client,
    started: call.started,
    ended: call.ended,
    attributes: list.flatten([
      [
        wire.text("gen_ai.operation.name", "chat"),
        wire.text("gen_ai.request.model", call.asked),
        wire.text("kumonren.outcome", outcome),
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
    kind: wire.internal,
    started: call.started,
    ended: call.ended,
    attributes: list.flatten([
      [
        wire.text("gen_ai.operation.name", "execute_tool"),
        wire.text("gen_ai.tool.name", name),
        wire.text("kumonren.outcome", outcome),
      ],
      private(texts, fn() {
        let arguments =
          wire.text("gen_ai.tool.call.arguments", shortened(call.arguments))
        case result {
          Some(content) -> [
            arguments,
            wire.text("gen_ai.tool.call.result", shortened(content)),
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
  |> wire.text(name, _)
}

fn span_id(turn_id: String, part: String) -> String {
  digest(turn_id <> "/" <> part, 8)
}

/// The first bytes of the SHA-256 digest in lower-case hex.
fn digest(text: String, bytes: Int) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(at_index: 0, length: bytes * 2)
}
