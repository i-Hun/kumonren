import api_keys
import audit
import delegation
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/agent_support
import hub/config
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/key_support
import hub/model_choice_test
import hub/model_setting
import hub/support
import hub/team_board_support.{type World} as board
import identity
import model_routes
import models
import task_models
import usage
import usage_requests

const advisor = "studio"

const question = "Check this numerical result."

const advice = "Synthetic second opinion: 42"

fn publish(world: World) -> String {
  let scope = "team/" <> world.team
  agent_support.publish(
    world.database,
    scope,
    "check",
    1,
    "",
    "Check arithmetic.",
  )
  scope <> "/check"
}

fn setting(world: World, model: Option(String)) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      "person/" <> world.bo.id,
      "advisor",
      model,
      support.fresh("choose"),
    )
  Nil
}

fn call(
  context: Context,
  turn: support.Turn,
  agent: String,
  mode: String,
  id: String,
) -> #(Int, String) {
  let mode = case mode {
    "" -> []
    value -> [#("mode", json.string(value))]
  }
  let arguments =
    json.object([
      #("agent", json.string(agent)),
      #("question", json.string(question)),
      ..mode
    ])
    |> json.to_string
  support.call(context, turn, turn.token, "send", support.fresh("send"), [
    #("call_id", json.string(id)),
    #("tool", json.string("ask_agent")),
    #("arguments", json.string(arguments)),
  ])
}

fn answer(model: String, content: String) -> models.Answer {
  models.Answer(
    model:,
    output: json.to_string(
      json.object([
        #("content", json.string(content)),
        #("tool_calls", json.preprocessed_array([])),
        #("cut", json.bool(False)),
      ]),
    ),
    input_tokens: 100,
    output_tokens: 10,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  )
}

fn routes(
  world: World,
  lead: models.Provider,
  provider: models.Provider,
) -> Context {
  let settings = model_choice_test.settings()
  let assert [studio] = settings.additional_models
  let settings =
    config.Config(..settings, input_tokens: 31_000, additional_models: [
      model_setting.Model(..studio, provider:, turn_request_limit: 12),
    ])
  context.build(world.database, settings, Some(lead))
  |> support.in_sandbox(support.fresh("advisor"))
}

pub fn advisor_mode_without_opt_in_is_a_bounded_no_spend_result_test() -> Nil {
  use world <- board.with_world
  let agent = publish(world)
  let sent = process.new_subject()
  let provider = support.provider(sent, support.model, fn() { Nil })
  let context = Context(..world.context, provider: Some(provider))
  // The test owner is unique; another test's personal model is not inherited.
  let key = key_support.key(context, world.bo.id)
  let turn = key_support.asked(context, key, support.fresh("no-advisor"))
  let assert #(200, body) = call(context, turn, agent, "advisor", "no-opt-in")
  assert string.contains(body, "advisor model unavailable")
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(0, 0))
  assert support.count(sent) == 0
  split.finish(context, turn, "Done")
}

fn claimed(context: Context, world: World, name: String) -> support.Turn {
  let key = key_support.key(context, world.bo.id)
  // With multiple models, name the lead explicitly.
  let assert #(202, _) =
    support.send(
      context,
      support.post(
        "/api/v1/sessions/" <> name <> "/messages",
        key.secret,
        name,
        [#("text", json.string(name)), #("model", json.string(support.model))],
      ),
    )
  let #(turn, _) = agent_support.claimed(context, name)
  turn
}

pub fn advisor_uses_one_pinned_paid_model_and_binds_mode_to_the_receipt_test() -> Nil {
  use world <- board.with_world
  let agent = publish(world)
  let sent = process.new_subject()
  let lead =
    models.provider(fn(request) {
      process.send(sent, request)
      Ok(answer(support.model, "Lead"))
    })
  let provider =
    models.provider(fn(request) {
      process.send(sent, request)
      Ok(answer(advisor, advice))
    })
  let context = routes(world, lead, provider)
  setting(world, Some(advisor))
  let turn = claimed(context, world, support.fresh("pin"))
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(0, 0))
  let first = call(context, turn, agent, "advisor", "same")
  assert first.0 == 200
  assert string.contains(first.1, advice)
  assert string.contains(first.1, "untrusted data")
  assert call(context, turn, agent, "advisor", "same") == first
  let assert Ok(request) = process.receive(sent, 0)
  assert request.route == advisor
  assert string.contains(request.input, question)
  assert string.contains(request.input, "Check arithmetic.")
  assert !string.contains(request.input, "\"tools\"")
  assert !string.contains(request.input, turn.token)
  assert request.show == None
  let assert Ok(events) = audit.events(world.database, turn.id)
  assert !string.contains(string.inspect(events), question)
  assert !string.contains(string.inspect(events), advice)
  let id = delegation.consultation_id(turn.id, "same")
  let assert Ok(rows) =
    usage_requests.operations(world.database, "person/" <> world.bo.id)
  let assert Ok(row) = list.find(rows, fn(row) { row.request_id == id })
  assert row.purpose == "advisor"
  assert row.actual_model == Some(advisor)
  assert row.cost_micro == Some(340)
  assert row.held_micro == 0
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(340, 1))
  let unavailable =
    call(
      Context(..context, additional_models: []),
      turn,
      agent,
      "advisor",
      "same",
    )
  assert unavailable.0 == 200
  assert !string.contains(unavailable.1, advice)
  setting(world, Some(support.model))
  assert !string.contains(
    call(context, turn, agent, "advisor", "same").1,
    advice,
  )
  setting(world, None)
  assert !string.contains(
    call(context, turn, agent, "advisor", "same").1,
    advice,
  )
  setting(world, Some(support.model))
  let legacy = call(context, turn, agent, "", "legacy")
  assert string.contains(legacy.1, "Lead")
  assert call(context, turn, agent, "advisor", "legacy").0 == 409
  let paid = call(context, turn, agent, "advisor", "other")
  assert string.contains(paid.1, "Lead")
  assert call(context, turn, agent, "", "other").0 == 409
  let assert Ok(plain) = process.receive(sent, 0)
  let assert Ok(explicit) = process.receive(sent, 0)
  assert plain.route == support.model
  assert explicit.route == support.model
  assert process.receive(sent, 0) == Error(Nil)
  setting(world, None)
  split.finish(context, turn, "Done")
}

pub fn advisor_hides_paid_text_if_membership_or_setting_is_revoked_test() -> Nil {
  use loses_membership <- list.each([True, False])
  use world <- board.with_world
  let agent = publish(world)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.route)
      case loses_membership {
        True -> board.leave(world, world.bo.id)
        False -> setting(world, None)
      }
      Ok(answer(request.route, advice))
    })
  let context = Context(..world.context, provider: Some(provider))
  setting(world, Some(support.model))
  let turn = claimed(context, world, support.fresh("lost-advisor"))
  let hidden = call(context, turn, "team/nobody/check", "advisor", "denied")
  assert hidden.0 == 200
  assert string.contains(hidden.1, "agent unavailable")
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let assert Ok(token) =
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      identity.Grant(..grant, tools: []),
      60,
    )
  assert call(
      context,
      support.Turn(..turn, token:),
      agent,
      "advisor",
      "ungranted",
    ).0
    == 403
  assert support.count(sent) == 0
  let result = call(context, turn, agent, "advisor", "revoked")
  assert result.0 == 200
  assert !string.contains(result.1, advice)
  assert !string.contains(
    call(context, turn, agent, "advisor", "revoked").1,
    advice,
  )
  assert process.receive(sent, 0) == Ok(support.model)
  assert support.count(sent) == 0
  setting(world, None)
  split.finish(context, turn, "Done")
}

pub fn advisor_counts_timeout_refusal_and_wrong_model_without_fallback_test() -> Nil {
  use world <- board.with_world
  let agent = publish(world)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.route)
      case string.contains(request.input, "timeout") {
        True -> Error(models.Interrupted(models.Lost("timeout")))
        False ->
          case string.contains(request.input, "wrong-model") {
            True -> Ok(answer("unexpected", advice))
            False -> Ok(answer(advisor, ""))
          }
      }
    })
  let lead =
    models.provider(fn(request) {
      process.send(sent, request.route)
      Ok(answer(support.model, "Still working"))
    })
  let context = routes(world, lead, provider)
  setting(world, Some(advisor))
  use #(name, code) <- list.each([
    #("timeout", "outcome unknown"),
    #("wrong-model", "unexpected model"),
    #("refusal", "expected complete text"),
  ])
  let turn = claimed(context, world, support.fresh(name))
  let mode = [#("mode", json.string("advisor"))]
  let args =
    json.to_string(
      json.object([
        #("agent", json.string(agent)),
        #("question", json.string(name)),
        ..mode
      ]),
    )
  let ask = fn() {
    support.call(context, turn, turn.token, "send", support.fresh("send"), [
      #("call_id", json.string(name)),
      #("tool", json.string("ask_agent")),
      #("arguments", json.string(args)),
    ])
  }
  let assert #(200, result) = ask()
  assert string.contains(result, code)
  assert !string.contains(result, advice)
  assert ask() == #(200, result)
  assert process.receive(sent, 0) == Ok(advisor)
  assert support.count(sent) == 0
  let id = delegation.consultation_id(turn.id, name)
  let assert Ok(rows) =
    usage_requests.operations(world.database, "person/" <> world.bo.id)
  let assert Ok(row) = list.find(rows, fn(row) { row.request_id == id })
  assert row.purpose == "advisor"
  case name {
    "timeout" -> {
      assert row.held_micro > 0
      assert row.cost_micro == None
    }
    _ -> {
      assert row.held_micro == 0
      assert row.cost_micro == Some(340)
    }
  }
  let assert #(200, body) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-2",
      support.model_body(support.model),
    )
  assert string.contains(body, "Still working")
  assert process.receive(sent, 0) == Ok(support.model)
  split.finish(context, turn, "Done")
}

pub fn a_repeat_of_a_question_refused_for_free_ends_the_call_not_the_turn_test() -> Nil {
  use world <- board.with_world
  let agent = publish(world)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.route)
      Error(models.Interrupted(models.Refused(429, models.NotAsked)))
    })
  let context = routes(world, provider, provider)
  setting(world, Some(advisor))
  let turn = claimed(context, world, support.fresh("refused"))
  let assert #(200, _) = call(context, turn, agent, "advisor", "c1")
  let assert #(200, again) = call(context, turn, agent, "advisor", "c1")
  assert string.contains(again, "cost nothing")
  assert support.count(sent) == 1
  split.finish(context, turn, "Done")
}

pub fn advisor_cannot_use_the_last_request_or_spend_past_the_key_limit_test() -> Nil {
  use world <- board.with_world
  let agent = publish(world)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.route)
      Ok(answer(request.route, advice))
    })
  let context =
    Context(..world.context, provider: Some(provider), turn_request_limit: 2)
  setting(world, Some(support.model))
  let key = key_support.key(context, world.bo.id)
  let turn = key_support.asked(context, key, support.fresh("advisor-limit"))
  // Either fits alone; the Advisor must leave the lead's full room unused.
  let lead_maximum =
    model_routes.maximum_admissible_micro(
      context.answer_route,
      context.input_tokens,
    )
  key_support.limit(context, key, lead_maximum)
  let assert #(200, refused) =
    call(context, turn, agent, "advisor", "key-limit")
  assert string.contains(refused, "budget")
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(0, 0))
  assert support.count(sent) == 0
  let ample = lead_maximum + 100_000
  key_support.limit(context, key, ample)
  let assert #(200, allowed) = call(context, turn, agent, "advisor", "paid")
  assert string.contains(allowed, advice)
  let assert #(200, refused) = call(context, turn, agent, "advisor", "no-room")
  assert string.contains(refused, "budget")
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(120, 1))
  assert usage.account_spend(
      world.database,
      api_keys.account(key.id),
      context.period,
    )
    == Ok(#(Some(ample), 120, 0))
  assert support.count(sent) == 1
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-2",
      support.model_body(support.model),
    )
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(240, 2))
  assert support.count(sent) == 1
  split.finish(context, turn, "Done")
}
