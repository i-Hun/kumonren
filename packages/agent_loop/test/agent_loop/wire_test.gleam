//// Behaviour of the JSON encoders.

import agent_loop
import agent_loop/domain
import agent_loop/ports
import agent_loop/support
import gleam/dynamic/decode
import gleam/json
import gleam/string

fn parses(text: String) {
  let assert Ok(_) = json.parse(from: text, using: decode.dynamic)
  Nil
}

pub fn messages_json_test() {
  let call = support.read_call("c1", support.report_a_name)
  let text =
    agent_loop.messages_json([
      ports.System("rules"),
      ports.User("read"),
      ports.Assistant("calling", [call]),
      ports.ToolResult("c1", "{\"rows\":[]}"),
    ])
  parses(text)
  assert string.contains(text, "\"role\":\"system\"")
  assert string.contains(text, "\"role\":\"user\"")
  assert string.contains(text, "\"role\":\"assistant\"")
  assert string.contains(text, "\"tool_calls\"")
  assert string.contains(text, "\"id\":\"c1\"")
  assert string.contains(text, "\"type\":\"function\"")
  assert string.contains(text, "\"name\":\"atlas.read\"")
  assert string.contains(text, "\"arguments\"")
  assert string.contains(text, "\"role\":\"tool\"")
  assert string.contains(text, "\"tool_call_id\":\"c1\"")
  assert string.contains(text, "\"content\"")
}

pub fn tools_json_test() {
  let parameters =
    json.object([
      #("type", json.string("object")),
      #("properties", json.object([#("report", json.object([]))])),
    ])
  let text =
    agent_loop.tools_json([
      ports.Tool(
        name: domain.read_tool,
        description: "Read one report.",
        parameters:,
      ),
    ])
  parses(text)
  assert string.contains(text, "\"type\":\"function\"")
  assert string.contains(text, "\"name\":\"atlas.read\"")
  assert string.contains(text, "\"description\":\"Read one report.\"")
  assert string.contains(text, "\"parameters\"")
  assert string.contains(text, "\"properties\"")
}

pub fn answer_json_test() {
  let draft = "private-draft-marker"
  let expected = support.expected_answer(draft)
  let text = agent_loop.answer_json(expected)
  parses(text)
  assert string.contains(text, "\"deltas\"")
  assert string.contains(text, "\"kind\":\"changed\"")
  assert string.contains(text, "\"kind\":\"added\"")
  assert string.contains(text, "\"kind\":\"removed\"")
  assert string.contains(text, "\"citations\"")
  assert string.contains(text, "\"pointer\"")
  assert string.contains(text, "\"delta_pct\"")
  assert string.contains(text, "\"aggregates\"")
  assert string.contains(text, "\"total_sessions_delta\"")
  assert string.contains(text, "\"unit\":\"sessions\"")
  assert !string.contains(text, draft)
  assert !string.contains(text, "\"draft\"")
}
