import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import mcp_calls.{NoAnswer, NoReply}

const any_text = "{\"type\":\"string\"}"

/// The hub's own field stands beside the id of the call, not in the arguments.
pub fn a_field_of_the_hub_goes_into_meta_test() -> Nil {
  let sent = process.new_subject()
  let gateway = fn(_, body) {
    process.send(sent, body)
    Error(NoReply)
  }
  let assert Ok(output) =
    json.parse(any_text, mcp_calls.output_schema_decoder())
  let assert NoAnswer =
    mcp_calls.call_tool(
      gateway,
      token: "tok",
      call_id: "c1",
      server: "crm",
      tool: "find",
      protocol: "2026-07-28",
      key: None,
      arguments: "{}",
      output:,
      reader: mcp_calls.for_model,
      show_error_text: False,
      meta: Some(#("kumonren.dev/key-version", "v")),
    )
  let assert Ok(body) = process.receive(sent, 0)
  let field = ["params", "_meta", "kumonren.dev/key-version"]
  assert json.parse(body, decode.at(field, decode.string)) == Ok("v")
  assert string.contains(body, "\"arguments\":{}")
}
