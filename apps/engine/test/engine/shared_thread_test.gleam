//// The shared thread's journal opening contains only the tools of its grant.

import engine/fake_hub
import engine/hub_client
import engine/personal_script
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

const instructions = "You answer in a thread."

fn claim(
  profile: String,
  tools: List(String),
  shared: Option(Bool),
) -> hub_client.Turn {
  let marker = case shared {
    None -> []
    Some(shared) -> [#("shared", json.bool(shared))]
  }
  let agent =
    json.object([
      #("name", json.string("shared thread")),
      #("instructions", json.string(instructions)),
      #("skills", json.bool(False)),
      ..marker
    ])
  let body =
    json.object([
      #("turn_id", json.string("t")),
      #("token", json.string("k")),
      #("model", json.string("m")),
      #("reports", json.array([], json.string)),
      #("claim_seconds", json.int(900)),
      #("question", json.string("Make a card")),
      #("tools", json.array(tools, json.string)),
      #("sandbox", json.null()),
      #("model_profile", json.string(profile)),
      #("agent", agent),
    ])
    |> json.to_string
  let assert hub_client.Claimed(turn) =
    hub_client.claim(fn(_) { Ok(#(200, body)) }, "engine", "claim", False)
  turn
}

fn opening(turn: hub_client.Turn) -> #(List(String), String) {
  let hub =
    fake_hub.start(fn(action, _) {
      case action {
        "model-calls" -> personal_script.says("done")
        "renew" -> personal_script.renewed
        "finish" -> Ok(#(200, "{}"))
        _ -> fake_hub.no_reply
      }
    })
  let end = fake_hub.run(hub.send, turn)
  let calls = hub.calls()
  process.send_exit(hub.pid)
  assert end == turn.Answered
  let assert Ok(call) =
    list.find(calls, fn(call) {
      fake_hub.action(call) == "events" && call.key == "journal-0"
    })
  let names =
    decode.at(
      ["replay", "tools"],
      decode.list(decode.at(["name"], decode.string)),
    )
  let texts =
    decode.at(["events"], decode.list(decode.at(["text"], decode.string)))
  let assert Ok(names) = json.parse(call.body, names)
  let assert Ok([prompt, _]) = json.parse(call.body, texts)
  #(names, prompt)
}

pub fn a_member_is_offered_only_the_granted_card_tool_test() -> Nil {
  use profile <- list.each(["guided", "free"])
  let #(names, prompt) = opening(claim(profile, ["create_card"], Some(True)))
  assert names == ["create_card"]
  assert prompt == instructions
}

pub fn a_shared_thread_with_no_granted_tools_advertises_none_test() -> Nil {
  use profile <- list.each(["guided", "free"])
  let #(names, _) = opening(claim(profile, [], Some(True)))
  assert names == []
}

pub fn an_ordinary_agent_named_shared_thread_keeps_its_context_tools_test() -> Nil {
  use marker <- list.each([None, Some(False)])
  let #(guided, prompt) = opening(claim("guided", [], marker))
  assert guided == ["read_result"]
  assert string.contains(prompt, "# Your job: shared thread")
  let #(free, _) = opening(claim("free", [], marker))
  assert free == ["list_results", "read_result", "edit_result"]
}
