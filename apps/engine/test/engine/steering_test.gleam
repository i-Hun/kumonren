//// Runs against the pre-steering engine API too. The sandbox sends the
//// correction while the read is still running, before returning its result.

import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, Call}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/string

const correction = "Keep the original file instead"

fn inbox(
  queue: Subject(#(Call, Subject(fake_hub.Reply))),
  pending: String,
) -> Nil {
  let #(call, reply) = process.receive_forever(queue)
  case call.path {
    "/api/v1/sessions/session/messages" -> {
      let assert Ok(text) =
        json.parse(call.body, decode.at(["text"], decode.string))
      process.send(reply, Ok(#(202, "{}")))
      inbox(
        queue,
        "{\"sequence\":2,\"text\":" <> json.to_string(json.string(text)) <> "}",
      )
    }
    "/internal/v1/turns/t1/steering" -> {
      process.send(reply, Ok(#(200, "{\"messages\":[" <> pending <> "]}")))
      inbox(queue, pending)
    }
    "/internal/v1/turns/t1/events" -> {
      process.send(reply, Ok(#(200, "{}")))
      inbox(queue, "")
    }
    _ -> panic as "unexpected inbox request"
  }
}

fn tools() -> fake_hub.Reply {
  let call = fn(id, name, arguments) {
    json.object([
      #("id", json.string(id)),
      #("name", json.string(name)),
      #("arguments", json.string(arguments)),
    ])
  }
  let output =
    json.object([
      #("content", json.string("")),
      #(
        "tool_calls",
        json.preprocessed_array([
          call("inspect", "read", "{\"path\":\"a\"}"),
          call(
            "overwrite",
            "write",
            "{\"path\":\"a\",\"content\":\"replacement\"}",
          ),
          call("check", "read", "{\"path\":\"b\"}"),
        ]),
      ),
    ])
  Ok(#(
    200,
    json.to_string(
      json.object([#("output", json.string(json.to_string(output)))]),
    ),
  ))
}

pub fn correction_during_a_tool_reaches_the_very_next_model_request_test() -> Nil {
  let ready = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() {
      let queue = process.new_subject()
      process.send(ready, queue)
      inbox(queue, "")
    })
  let assert Ok(queue) = process.receive(ready, 1000)
  let requests = process.new_subject()
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", key -> {
          process.send(requests, call)
          case key {
            "model-1" -> tools()
            _ -> personal_script.says("Kept it")
          }
        }
        _, _ -> Ok(#(200, "{}"))
      }
    })
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "messages" | "steering" ->
        process.call(queue, 1000, fn(reply) { #(call, reply) })
      "events" -> {
        let answer = hub.send(call)
        case string.contains(call.body, correction) {
          True -> process.call(queue, 1000, fn(reply) { #(call, reply) })
          False -> answer
        }
      }
      _ -> hub.send(call)
    }
  }
  let commands = process.new_subject()
  let sandbox =
    fake_sandbox.start(in: launcher.Running, seen: commands, answer: fn(_) {
      let body =
        json.to_string(json.object([#("text", json.string(correction))]))
      let assert Ok(#(202, _)) =
        send(Call(
          "/api/v1/sessions/session/messages",
          "user",
          "edit",
          body,
          1000,
        ))
      fake_sandbox.printed("original\n")
    })
  assert personal_script.run(send, sandbox.launcher) == turn.Answered
  process.kill(pid)
  let assert [first, next] = fake_sandbox.received(requests)
  assert first.path == "/internal/v1/turns/t1/model-calls"
  assert next.path == first.path && next.key == "model-2"
  let assert Ok(input) =
    json.parse(next.body, decode.at(["input"], decode.string))
  let message = {
    use role <- decode.field("role", decode.string)
    use content <- decode.field("content", decode.string)
    use id <- decode.optional_field("tool_call_id", "", decode.string)
    decode.success(#(role, content, id))
  }
  let assert Ok(messages) =
    json.parse(input, decode.at(["messages"], decode.list(message)))
  assert list.last(messages) == Ok(#("user", correction, ""))
  let assert [
    _,
    _,
    _,
    #("tool", read, "inspect"),
    #("tool", skipped, "overwrite"),
    #("tool", also_skipped, "check"),
    _,
  ] = messages
  assert string.contains(read, "original")
  assert skipped == also_skipped && string.contains(skipped, "Skipped")
  let assert [_] = fake_sandbox.received(commands)
  Nil
}
