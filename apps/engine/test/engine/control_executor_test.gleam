//// A background lead controls one particular attempt. The hub records the
//// command by call id, so recovery must keep both the key and the arguments.

import engine/fake_hub.{type Hub}
import engine/hub_client.{type Call}
import engine/personal_script
import engine/turn
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

const command = [
  #("handle", "part"),
  #("attempt", "old"),
  #("action", "resume"),
  #("text", "Check the second page."),
]

fn lead(tools: List(String)) -> hub_client.Turn {
  hub_client.Turn(..personal_script.claimed, tools:, sandbox: None)
}

fn hub() -> Hub {
  fake_hub.start(fn(action, call: Call) {
    case action, call.key {
      "model-calls", "model-1" ->
        personal_script.asks("control_executor", command)
      "model-calls", _ -> personal_script.says("Done")
      "send", _ ->
        Ok(#(
          200,
          "{\"state\":\"done\",\"content\":\"{\\\"attempt\\\":\\\"replacement\\\"}\"}",
        ))
      "finish", _ -> Ok(#(200, "{}"))
      _, _ -> fake_hub.no_reply
    }
  })
}

fn calls(hub: Hub, action: String) -> List(Call) {
  list.filter(hub.calls(), fn(call) { fake_hub.action(call) == action })
}

pub fn only_the_granted_lead_can_address_an_executor_test() -> Nil {
  use tools <- list.each([
    [],
    ["split_task"],
    ["split_task", "control_executor"],
  ])
  let hub = hub()
  assert fake_hub.run(hub.send, lead(tools)) == turn.Answered
  let assert [request, next] = calls(hub, "model-calls")
  let assert Ok(input) =
    json.parse(request.body, decode.at(["input"], decode.string))
  let tool = {
    use name <- decode.subfield(["function", "name"], decode.string)
    use schema <- decode.subfield(["function", "parameters"], decode.dynamic)
    decode.success(#(name, schema))
  }
  let assert Ok(offered) =
    json.parse(input, decode.at(["tools"], decode.list(tool)))
  let control = list.key_find(offered, "control_executor")
  case list.contains(tools, "control_executor") {
    False -> {
      assert control == Error(Nil)
      assert calls(hub, "send") == []
      assert string.contains(next.body, "unknown tool")
    }
    True -> {
      let assert Ok(schema) = control
      let strings = decode.list(decode.string)
      assert decode.run(schema, decode.at(["required"], strings))
        == Ok(["handle", "attempt", "action"])
      let actions = decode.at(["properties", "action", "enum"], strings)
      assert decode.run(schema, actions)
        == Ok(["inspect", "steer", "stop", "resume"])
      let text = decode.at(["properties", "text", "type"], decode.string)
      assert decode.run(schema, text) == Ok("string")
      assert decode.run(
          schema,
          decode.at(["additionalProperties"], decode.bool),
        )
        == Ok(False)
      assert string.contains(next.body, "replacement")
    }
  }
  process.kill(hub.pid)
}

pub fn a_lost_resume_reply_is_looked_up_only_until_recorded_test() -> Nil {
  let hub = hub()
  let lead = lead(["split_task", "control_executor"])
  let gate = process.new_subject()
  let lost = fn(call: Call) {
    let reply = hub.send(call)
    case fake_hub.action(call) {
      "send" -> {
        process.send(gate, "sent")
        process.sleep_forever()
      }
      _ -> Nil
    }
    reply
  }
  let engine =
    process.spawn_unlinked(fn() {
      let _ = fake_hub.run(lost, lead)
      process.send(gate, "ended")
    })
  assert process.receive(gate, 5000) == Ok("sent")
  process.kill(engine)
  let lead = hub_client.Turn(..lead, token: "next-claim")
  assert fake_hub.run(hub.send, lead) == turn.Answered
  // A restart after the result was journaled must not dispatch again.
  assert fake_hub.run(hub.send, lead) == turn.Answered
  let assert [sent, lookup] = calls(hub, "send")
  assert sent.key == lookup.key
  assert sent.body == lookup.body
  let field = fn(name) {
    json.parse(sent.body, decode.at([name], decode.string))
  }
  assert field("call_id") == Ok("call")
  assert field("tool") == Ok("control_executor")
  let assert Ok(arguments) = field("arguments")
  assert json.parse(arguments, decode.dict(decode.string, decode.string))
    == Ok(dict.from_list(command))
  let assert [_, next] = calls(hub, "model-calls")
  assert string.contains(next.body, "replacement")
  process.kill(hub.pid)
}
