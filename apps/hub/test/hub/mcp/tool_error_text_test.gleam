//// Published disclosure policy through the model's call tool and the gateway.

import approvals
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/approval_target
import hub/mcp/tools_support.{type Hub, Says}
import hub/send_support
import hub/support.{type Turn}
import mcp_calls

const failure =
  "\"result\":{\"isError\":true,\"_meta\":{\"show_error_text\":true},\"content\":[{\"type\":\"text\",\"text\":\"try a different customer id\"}],\"structuredContent\":{\"id\":7,\"name\":\"PRIVATE\"}}"

const schema =
  "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\"}}}"

const filtered =
  "the tool failed: {\"id\":7}\n[the answer had more, which you may not see]"

pub fn omitted_or_false_error_text_keeps_schema_filtering_test() -> Nil {
  use hub <- tools_support.hub(Says(failure))
  tools_support.text("ask")
  |> string.replace("{\"type\":\"string\"}", schema)
  |> string.replace(
    "\"mode\":\"ask\"",
    "\"show_error_text\":false,\"mode\":\"ask\"",
  )
  |> tools_support.publish(hub, _)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  use #(id, tool) <- list.each([#("c1", "drop"), #("c2", "find")])
  let reply = tools_support.call(hub, turn, id, tool, "{}")
  assert send_support.content(reply) == filtered
  assert diagnostic(reply) == None
}

fn opted_in(run: fn(Hub) -> Nil) -> Nil {
  use hub <- tools_support.hub(Says(failure))
  tools_support.text("ask")
  |> string.replace("{\"type\":\"string\"}", schema)
  |> string.replace("\"mode\":", "\"show_error_text\":true,\"mode\":")
  |> tools_support.publish(hub, _)
  run(hub)
}

pub fn a_free_call_shows_diagnostics_only_in_its_fresh_model_reply_test() -> Nil {
  use hub <- opted_in
  let #(_, turn) = send_support.claimed(hub.context)
  assert_fresh_and_replay(hub, turn, "find")
  let route = approval_target.fingerprint("http://crm/mcp")
  assert mcp_calls.find_call(
      hub.database,
      turn.id,
      "c1",
      hub.server <> "/find",
      "{}",
      None,
      Some(route),
    )
    == Ok(mcp_calls.Finished(filtered))
}

pub fn a_held_call_shows_diagnostics_only_in_its_fresh_model_reply_test() -> Nil {
  use hub <- opted_in
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  assert_fresh_and_replay(hub, turn, "drop")
  let assert Ok(Some(receipt)) =
    approvals.find_send(hub.database, turn.id, "c1")
  assert receipt.result == Some(filtered)
  assert mcp_calls.find_call(
      hub.database,
      turn.id,
      "c1",
      hub.server <> "/drop",
      "{}",
      None,
      None,
    )
    == Ok(mcp_calls.Finished(filtered))
}

pub fn a_whole_call_returns_only_its_program_result_test() -> Nil {
  use hub <- opted_in
  let #(_, turn) = send_support.claimed(hub.context)
  let args =
    json.object([
      #("tool", json.string(hub.server <> "/find")),
      #("arguments", json.object([])),
    ])
  let reply =
    support.call(hub.context, turn, turn.token, "send", "call", [
      #("call_id", json.string("c1")),
      #("tool", json.string("call_tool")),
      #("arguments", json.string(json.to_string(args))),
      #("whole", json.bool(True)),
    ])
  let assert Ok(error) =
    json.parse(send_support.content(reply), decode.at(["error"], decode.string))
  assert error == filtered
  assert diagnostic(reply) == None
  assert tools_support.sends(hub) == 1
}

fn assert_fresh_and_replay(hub: Hub, turn: Turn, tool: String) -> Nil {
  let call = fn() { tools_support.call(hub, turn, "c1", tool, "{}") }
  let first = call()
  assert send_support.content(first) == filtered
  assert diagnostic(first)
    == Some("the tool failed: try a different customer id")
  let repeated = call()
  assert send_support.content(repeated) == filtered
  assert diagnostic(repeated) == None
  assert tools_support.sends(hub) == 1
}

fn diagnostic(reply: #(Int, String)) -> Option(String) {
  let decoder =
    decode.optional_field(
      "diagnostic",
      None,
      decode.optional(decode.string),
      decode.success,
    )
  let assert Ok(value) = json.parse(reply.1, decoder)
  value
}
