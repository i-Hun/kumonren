//// JSON encoders for the model wire format and for the hub.

import agent_loop/domain
import agent_loop/ports
import agent_loop/run_turn/domain as turn
import agent_loop/tools
import gleam/json
import gleam/option.{None, Some}

/// The name of a finish in the events that the hub gets.
pub fn finish_reason(finish: turn.Finish) -> String {
  case finish {
    turn.Stop -> "stop"
    turn.ToolUse -> "tool_use"
    turn.Length -> "length"
  }
}

/// The name of an outcome in the events that the hub gets. It says nothing of
/// the content.
pub fn report_outcome(report: tools.ToolReport) -> String {
  case report {
    tools.Returned(..) | tools.Diagnosed(..) | tools.Showed(..) -> "returned"
    tools.Errored(..) -> "errored"
    tools.Aborted(_) -> "aborted"
    tools.NeedsHuman(_) -> "held"
  }
}

/// The messages as the hub takes them. An image is only its name.
pub fn messages_json(messages: List(ports.Message)) -> String {
  json.to_string(json.array(from: messages, of: message_json))
}

/// The definitions in the function format that OpenAI introduced.
pub fn tools_json(tools: List(ports.Tool)) -> String {
  json.to_string(json.array(from: tools, of: tool_json))
}

/// The public part of the answer. The private draft is not in it; an adapter
/// sends `answer.draft` separately.
pub fn answer_json(answer: domain.Answer) -> String {
  json.to_string(
    json.object([
      #("deltas", json.array(from: answer.deltas, of: delta_json)),
      #(
        "aggregates",
        json.array(from: [answer.total_sessions_delta], of: aggregate_json),
      ),
    ]),
  )
}

fn message_json(message: ports.Message) -> json.Json {
  case message {
    ports.System(text) ->
      json.object([
        #("role", json.string("system")),
        #("content", json.string(text)),
      ])
    ports.User(text) ->
      json.object([
        #("role", json.string("user")),
        #("content", json.string(text)),
      ])
    ports.Assistant(text, reasoning, tool_calls) -> {
      let calls = case tool_calls {
        [] -> []
        _ -> [#("tool_calls", json.array(from: tool_calls, of: tool_call_json))]
      }
      let rest = case reasoning {
        "" -> calls
        _ -> [#("reasoning_content", json.string(reasoning)), ..calls]
      }
      json.object([
        #("role", json.string("assistant")),
        #("content", json.string(text)),
        ..rest
      ])
    }
    ports.ToolResult(call_id, content, image) -> {
      let image = case image {
        None -> []
        Some(name) -> [#("image", json.string(name))]
      }
      json.object([
        #("role", json.string("tool")),
        #("tool_call_id", json.string(call_id)),
        #("content", json.string(content)),
        ..image
      ])
    }
  }
}

fn tool_call_json(tool_call: ports.ToolCall) -> json.Json {
  json.object([
    #("id", json.string(tool_call.id)),
    #("type", json.string("function")),
    #(
      "function",
      json.object([
        #("name", json.string(tool_call.name)),
        #("arguments", json.string(tool_call.arguments)),
      ]),
    ),
  ])
}

fn tool_json(tool: ports.Tool) -> json.Json {
  json.object([
    #("type", json.string("function")),
    #(
      "function",
      json.object([
        #("name", json.string(tool.name)),
        #("description", json.string(tool.description)),
        #("parameters", tool.parameters),
      ]),
    ),
  ])
}

fn delta_json(delta: domain.Delta) -> json.Json {
  case delta {
    domain.Changed(store:, field:, before:, after:, difference:, percent:) ->
      json.object([
        #("kind", json.string("changed")),
        #("store", json.string(store)),
        #("field", json.string(field)),
        #("value_a", json.int(before.value)),
        #("value_b", json.int(after.value)),
        #("delta", json.int(difference)),
        #("delta_pct", json.float(percent)),
        #("citations", json.array(from: [before, after], of: citation_json)),
      ])
    domain.Added(store:, field:, after:) ->
      json.object([
        #("kind", json.string("added")),
        #("store", json.string(store)),
        #("field", json.string(field)),
        #("value_b", json.int(after.value)),
        #("citations", json.array(from: [after], of: citation_json)),
      ])
    domain.Removed(store:, field:, before:) ->
      json.object([
        #("kind", json.string("removed")),
        #("store", json.string(store)),
        #("field", json.string(field)),
        #("value_a", json.int(before.value)),
        #("citations", json.array(from: [before], of: citation_json)),
      ])
  }
}

fn citation_json(citation: domain.Citation) -> json.Json {
  json.object([
    #("report", json.string(citation.report)),
    #("pointer", json.string(citation.pointer)),
    #("value", json.int(citation.value)),
  ])
}

fn aggregate_json(aggregate: domain.Aggregate) -> json.Json {
  json.object([
    #("name", json.string("total_sessions_delta")),
    #("unit", json.string("sessions")),
    #("value_a", json.int(aggregate.value_a)),
    #("value_b", json.int(aggregate.value_b)),
    #("value", json.int(aggregate.difference)),
    #("delta_pct", json.float(aggregate.percent)),
  ])
}
