import gleam/erlang/process
import gleam/json
import gleam/option.{Some}
import gleam/string
import hub/support
import models

const baseline =
  "{\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"call_tool\",\"arguments\":\"{}\"}}]},{\"role\":\"tool\",\"tool_call_id\":\"c1\",\"content\":\"filtered reply\"}]}"

const diagnostic = "the tool failed: try another customer id"

pub fn a_fresh_turn_projection_and_its_baseline_replay_cost_one_send_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.input)
      Ok(models.Answer(support.model, "synthetic output", 10, 2, 0, 0))
    })
  let context = support.hub(database, Some(provider))
  let turn = support.claimed(context, support.fresh("s"))
  let overlay =
    json.object([
      #("call_id", json.string("c1")),
      #("text", json.string(diagnostic)),
    ])
  let ask = fn(key, input, overlays) {
    support.call(context, turn, turn.token, "model-calls", key, [
      #("tool_diagnostics", json.array(overlays, fn(value) { value })),
      ..support.model_body_with(support.model, input)
    ])
  }
  assert ask("other", baseline, [overlay])
    == #(422, "{\"error\":\"invalid_body\"}")
  let assert #(200, first) = ask("model-1", baseline, [overlay])
  assert support.text_of(first, "output") == "synthetic output"
  let assert Ok(sent) = process.receive(sends, 0)
  assert string.contains(sent, diagnostic)
  assert !string.contains(sent, "filtered reply")
  assert ask("model-1", baseline, [overlay]) == #(200, first)
  assert ask("model-1", baseline, []) == #(200, first)
  let changed = string.replace(baseline, "filtered reply", "different reply")
  let reused = #(409, "{\"error\":\"idempotency_key_reused\"}")
  assert ask("model-1", changed, []) == reused
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body_with(support.model, baseline),
    )
    == reused
  assert support.count(sends) == 0
}
