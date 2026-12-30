import agent_loop
import engine/hub_client
import engine/personal_script
import engine/sending
import gleam/dynamic/decode
import gleam/json
import gleam/string

pub fn the_helper_tool_is_offered_only_if_the_hub_grants_it_test() -> Nil {
  let no_tools = hub_client.Turn(..personal_script.claimed, tools: [])
  assert sending.offered(no_tools) == []
  let helper = hub_client.Turn(..no_tools, tools: ["message_helper"])
  let offered = sending.offered(helper)
  let assert [_] = offered
  let schema = agent_loop.tools_json(offered)
  assert string.contains(
    schema,
    "\"required\":[\"handle\",\"attempt\",\"text\"]",
  )
  assert string.contains(schema, "\"additionalProperties\":false")
}

pub fn the_helper_call_forwards_plain_text_and_the_exact_attempt_to_the_hub_test() -> Nil {
  let helper =
    hub_client.Turn(..personal_script.claimed, tools: ["message_helper"])
  let arguments =
    "{\"handle\":\"peer\",\"attempt\":\"attempt1\",\"text\":\"check this\"}"
  let call = agent_loop.tool_call("peer-call", "message_helper", arguments)
  let send = fn(request: hub_client.Call) {
    assert string.ends_with(request.path, "/send")
    assert request.token == helper.token
    let body = {
      use id <- decode.field("call_id", decode.string)
      use name <- decode.field("tool", decode.string)
      use args <- decode.field("arguments", decode.string)
      decode.success(#(id, name, args))
    }
    assert json.parse(request.body, body)
      == Ok(#("peer-call", "message_helper", arguments))
    Ok(#(200, "{\"state\":\"done\",\"content\":\"sent\"}"))
  }
  assert sending.run_or(send, helper, call, fn() {
      agent_loop.errored("peer-call", "not dispatched")
    })
    == agent_loop.returned("peer-call", "sent")
}
