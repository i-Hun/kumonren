import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/model_chain_support as chain
import hub/model_setting
import hub/model_setting_test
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
  // Another input under the id ends the claim: nothing is sent in it any more.
  let over = #(409, "{\"error\":\"claim_lost\"}")
  assert ask("model-1", changed, []) == over
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body_with(support.model, baseline),
    )
    == over
  assert support.count(sends) == 0
}

/// Refuses the first `refusals` sends with `status` and reports every send.
fn refusing(
  sends: process.Subject(String),
  status: Int,
  refusals: Int,
  answering: String,
) -> models.Provider {
  let refused = process.new_subject()
  list.repeat(Nil, refusals) |> list.each(process.send(refused, _))
  models.provider(fn(request) {
    process.send(sends, request.input)
    case process.receive(refused, 0) {
      Ok(Nil) ->
        Error(models.Interrupted(models.Refused(status, models.NotAsked)))
      Error(Nil) ->
        Ok(models.Answer(answering, "synthetic output", 10, 2, 0, 0))
    }
  })
}

/// One refused and one paid send, then replays that send nothing.
fn replays_after_refusal(
  context: context.Context,
  turn: support.Turn,
  model: String,
  sends: process.Subject(String),
) -> Nil {
  let overlay =
    json.object([
      #("call_id", json.string("c1")),
      #("text", json.string(diagnostic)),
    ])
  let ask = fn(input, overlays) {
    support.call(context, turn, turn.token, "model-calls", "model-1", [
      #("tool_diagnostics", json.array(overlays, fn(value) { value })),
      ..support.model_body_with(model, input)
    ])
  }
  let assert #(200, first) = ask(baseline, [overlay])
  assert support.count(sends) == 2
  let assert #(200, replayed) = ask(baseline, [])
  assert support.text_of(replayed, "output") == support.text_of(first, "output")
  let assert #(200, again) = ask(baseline, [overlay])
  assert support.text_of(again, "output") == support.text_of(first, "output")
  let changed = string.replace(baseline, "filtered reply", "different reply")
  assert ask(changed, []) == #(409, "{\"error\":\"claim_lost\"}")
  assert support.count(sends) == 0
}

fn single_route(status: Int) -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(database, Some(refusing(sends, status, 1, support.model)))
  let assert Ok(retry) = models.retry_policy(2, 1, 1000, 620_000)
  let context = Context(..context, retry:)
  let turn = support.claimed(context, support.fresh("s"))
  replays_after_refusal(context, turn, support.model, sends)
}

pub fn a_refused_single_send_is_passed_on_replay_test() -> Nil {
  single_route(500)
}

pub fn a_refunded_single_send_is_passed_on_replay_test() -> Nil {
  single_route(503)
}

pub fn a_refused_primary_is_passed_to_the_spare_on_replay_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert [other] = config.additional_models
  let spare =
    model_setting.Model(..other, provider: refusing(sends, 500, 0, "local"))
  let context =
    support.hub(database, Some(refusing(sends, 500, 1, support.model)))
  let turn = support.claimed(context, support.fresh("s"))
  let assert Ok(retry) = models.retry_policy(1, 1, 1000, 620_000)
  let context = Context(..context, additional_models: [spare], retry:)
  replays_after_refusal(context, turn, support.model, sends)
}

pub fn a_refused_chain_route_is_passed_on_replay_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
  ])
  let assert [a, _] = world.names
  let sends = process.new_subject()
  let additional =
    list.map(world.context.additional_models, fn(model) {
      let refusals = case model.model == a {
        True -> 1
        False -> 0
      }
      let provider = refusing(sends, 500, refusals, model.model)
      model_setting.Model(..model, provider:)
    })
  let context = Context(..world.context, additional_models: additional)
  replays_after_refusal(context, world.turn, a, sends)
}
