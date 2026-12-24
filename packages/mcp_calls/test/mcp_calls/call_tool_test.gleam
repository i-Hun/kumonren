//// One call through the gateway, as the server and the model see it.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string
import mcp_calls.{Answered, Failed, NoAnswer, Refused}

fn call(
  gateway: mcp_calls.Gateway,
  protocol: String,
  arguments: String,
) -> mcp_calls.Outcome {
  mcp_calls.call_tool(
    gateway,
    token: "tok",
    call_id: "c1",
    server: "crm",
    tool: "find",
    protocol:,
    arguments:,
  )
}

fn answered(body: String) -> mcp_calls.Outcome {
  call(fn(_, _) { Ok(body) }, "2026-07-28", "{}")
}

pub fn a_call_is_sent_once_with_the_token_and_its_id_test() -> Nil {
  let sent = process.new_subject()
  let gateway = fn(headers, body) {
    process.send(sent, #(headers, body))
    Error(Nil)
  }
  assert call(gateway, "2026-07-28", "{\"id\":7}") == NoAnswer
  let assert Ok(#(headers, body)) = process.receive(sent, 0)
  assert process.receive(sent, 0) == Error(Nil)
  let header = list.key_find(headers, _)
  assert header("authorization") == Ok("Bearer tok")
  assert header("mcp-protocol-version") == Ok("2026-07-28")
  assert header("mcp-method") == Ok("tools/call")
  assert header("mcp-name") == Ok("crm_find")
  let text = fn(path) { json.parse(body, decode.at(path, decode.string)) }
  assert text(["method"]) == Ok("tools/call")
  assert text(["params", "name"]) == Ok("crm_find")
  assert text(["params", "_meta", "kumoren.dev/call"]) == Ok("c1")
  assert text(["params", "_meta", "io.modelcontextprotocol/protocolVersion"])
    == Ok("2026-07-28")
  assert json.parse(body, decode.at(["params", "arguments", "id"], decode.int))
    == Ok(7)
  // The token is for the gateway, not for the server.
  assert !string.contains(body, "tok\"")
}

pub fn an_older_server_gets_no_newer_fields_test() -> Nil {
  let sent = process.new_subject()
  let gateway = fn(headers, body) {
    process.send(sent, #(headers, body))
    Error(Nil)
  }
  let _ = call(gateway, "2025-11-25", "{}")
  let assert Ok(#(_, body)) = process.receive(sent, 0)
  assert string.contains(body, "kumoren.dev/call")
  assert !string.contains(body, "io.modelcontextprotocol")
}

pub fn arguments_that_are_no_object_are_not_sent_test() -> Nil {
  let gateway = fn(_, _) { panic as "sent" }
  assert call(gateway, "2026-07-28", "[]") == NoAnswer
}

pub fn the_texts_of_the_answer_go_to_the_model_test() -> Nil {
  let result = fn(result) {
    answered("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":" <> result <> "}")
  }
  assert result(
      "{\"content\":[{\"type\":\"text\",\"text\":\"a\"},{\"type\":\"image\",\"data\":\"x\"},{\"type\":\"text\",\"text\":\"b\"}]}",
    )
    == Answered("a\n[image, not shown]\nb")
  assert result("{\"content\":[]}") == Answered("done, without a text")
  assert result(
      "{\"isError\":true,\"content\":[{\"type\":\"text\",\"text\":\"no such id\"}]}",
    )
    == Answered("the tool failed: no such id")
  assert result("{\"isError\":true,\"content\":[]}")
    == Answered("the tool failed, without a text")
  assert result("{\"resultType\":\"input_required\",\"content\":[]}")
    == Answered("the tool needs input that we cannot give")
}

pub fn a_no_of_the_hub_is_not_an_answer_of_the_tool_test() -> Nil {
  let body = fn(failed, text) {
    "{\"id\":1,\"result\":{\"isError\":"
    <> failed
    <> ",\"content\":[{\"type\":\"text\",\"text\":\""
    <> text
    <> "\"}]}}"
  }
  let text = "kumoren refused: needs_yes"
  assert answered(body("true", text)) == Refused("needs_yes")
  assert answered(body("false", text)) == Answered(text)
}

pub fn an_error_says_nothing_about_the_server_test() -> Nil {
  assert answered(
      "{\"id\":1,\"error\":{\"code\":-32603,\"message\":\"timeout\"}}",
    )
    == Failed("timeout")
  assert answered("<html>") == NoAnswer
  assert answered("{}") == NoAnswer
}

pub fn the_answer_may_come_as_a_stream_test() -> Nil {
  let stream =
    "event: message\r\ndata: {\"method\":\"notifications/progress\"}\r\n\r\nid: 2\r\ndata: {\"id\":1,\r\ndata: \"result\":{\"content\":[{\"type\":\"text\",\"text\":\"late\"}]}}\r\n\r\n"
  assert answered(stream) == Answered("late")
}

pub fn a_long_answer_is_cut_between_letters_test() -> Nil {
  let body = fn(text) {
    "{\"id\":1,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\""
    <> text
    <> "\"}]}}"
  }
  let whole = string.repeat("a", 20_000)
  assert answered(body(whole)) == Answered(whole)
  let assert Answered(cut) = answered(body("a" <> string.repeat("й", 10_000)))
  assert string.starts_with(cut, "a" <> string.repeat("й", 9999) <> "\n[cut")
  assert string.contains(cut, "20001 bytes")
  assert answered(body("a\\u0000b")) == Answered("ab")
}
