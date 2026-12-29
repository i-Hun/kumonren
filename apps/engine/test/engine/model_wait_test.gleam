//// A turn that waits for a model, against a scripted hub.

import engine/fake_hub
import engine/hub_client.{type Call}
import engine/turn
import engine/turn_test
import gleam/erlang/process
import gleam/list
import gleam/string

pub fn a_turn_that_waits_after_its_tools_does_not_run_them_again_test() -> Nil {
  let calls = process.new_subject()
  let cooling = fn(action: String, call: Call) {
    case action, call.key {
      "model-calls", "model-2" -> Ok(#(409, "{\"error\":\"models_cooling\"}"))
      _, _ -> turn_test.honest(action, call)
    }
  }
  // One journal: what outlives the engine that waited.
  let kept = fake_hub.start(fn(_, _) { fake_hub.no_reply })
  let send = turn_test.scripted(kept, calls, cooling)
  let claimed = turn_test.claimed(["a", "b"])
  assert fake_hub.run(send, claimed) == turn.Waiting
  assert turn_test.keys(turn_test.received(calls))
    == ["model-1", "tool", "tool", "model-2", "wait"]

  // The hub woke the turn: a new claim, a new engine, the same journal.
  let recovered = turn_test.scripted(kept, calls, turn_test.honest)
  let claimed = hub_client.Turn(..claimed, token: "second-token")
  assert fake_hub.run(recovered, claimed) == turn.Answered
  let made = turn_test.received(calls)
  assert turn_test.keys(made) == ["model-2", "finish"]
  let assert [model, _] = made
  assert string.contains(model.body, "tool_call_id")
  assert list.all(made, fn(call) { call.token == "second-token" })
}
