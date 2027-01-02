//// A caller chooses once. Neither a restart nor an engine picks a new route.

import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support.{type Browser} as browser
import hub/budget_setting
import hub/company_people
import hub/config
import hub/context.{type Context}
import hub/key_support
import hub/model_setting
import hub/support
import sessions
import task_models
import usage

const second = "studio"

pub fn settings() -> config.Config {
  let values =
    list.append(support.settings(), [
      #("KUMONREN_ADDITIONAL_MODELS", "STUDIO"),
      #("KUMONREN_STUDIO_MODEL", second),
      #("KUMONREN_STUDIO_MODEL_PROFILE", "guided"),
      #("KUMONREN_STUDIO_PRICE_VERSION", "studio-1"),
      #("KUMONREN_STUDIO_INPUT_PRICE", "3000000"),
      #("KUMONREN_STUDIO_OUTPUT_PRICE", "4000000"),
      #("KUMONREN_STUDIO_MAX_OUTPUT_TOKENS", "1000"),
      #("KUMONREN_STUDIO_CONTEXT_TOKENS", "11000"),
      #("KUMONREN_STUDIO_MODEL_IMAGE_TOKENS", "100"),
      #("KUMONREN_STUDIO_MODEL_URL", "http://studio.invalid/v1"),
      #("KUMONREN_STUDIO_MODEL_KEY", "studio-secret"),
      #("KUMONREN_STUDIO_MODEL_TIMEOUT_SECONDS", "30"),
      #("KUMONREN_STUDIO_TURN_LIMIT_MICRO", "50000"),
      #("KUMONREN_STUDIO_TURN_REQUEST_LIMIT", "1"),
    ])
    |> dict.from_list
  let assert Ok(settings) = config.read(support.reader(values))
  settings
}

fn send(
  context: Context,
  user: Browser,
  name: String,
  key: String,
  model: Option(String),
) -> #(Int, String) {
  let choice = case model {
    None -> []
    Some(name) -> [#("model", json.string(name))]
  }
  support.post("/api/v1/sessions/" <> name <> "/messages", "", key, [
    #("text", json.string(name)),
    ..choice
  ])
  |> browser.with_cookie(user.cookie)
  |> browser.with_key(user.form_key)
  |> support.send(context, _)
}

pub fn only_names_are_advertised_test() -> Nil {
  use database <- support.with_database
  let context = context.build(database, settings(), None)
  let request =
    browser.ask(browser.sign_in(context), http.Get, "/api/v1/agents")
  let assert #(200, body) = support.send(context, request)
  assert json.parse(body, decode.at(["models"], decode.list(decode.string)))
    == Ok([support.model, second])
  assert !string.contains(body, "studio-secret")
  assert !string.contains(body, "studio.invalid")
}

fn budget(context: Context) -> usage.Budget {
  let assert Ok(Some(current)) =
    usage.budget(context.database, context.account, context.period)
  current
}

fn choose_with_token(
  context: Context,
  token: String,
  name: String,
  key: String,
  model: String,
) -> #(Int, String) {
  let path = "/api/v1/sessions/" <> name <> "/messages"
  support.post(path, token, key, [
    #("text", json.string(name)),
    #("model", json.string(model)),
  ])
  |> support.send(context, _)
}

pub fn without_a_choice_the_first_model_answers_test() -> Nil {
  use database <- support.with_database
  let config = settings()
  let assert Ok(Nil) = budget_setting.write(database, config)
  let context = context.build(database, config, None)
  let user = browser.sign_in(context)
  let name = support.fresh("local")
  assert send(context, user, name, "r-1", None)
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  assert sessions.session_model(database, session_id: name)
    == Ok(Some(support.model))
  // The choice is made with the first message.
  assert send(context, user, name, "r-1", Some(second))
    == #(412, "{\"error\":\"other_model\"}")
  let turn = claim(context, name, support.model)
  let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, "drained")
  Nil
}

pub fn a_program_key_without_a_choice_gets_the_first_model_test() -> Nil {
  use database <- support.with_database
  let config = settings()
  let assert Ok(Nil) = budget_setting.write(database, config)
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = context.build(database, config, Some(provider))
  let owner = company_people.someone(database, "Ann")
  let key = key_support.key(context, owner.id)
  let name = support.fresh("program")
  assert key_support.say(context, key, name, name)
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  let id = key_support.session(context, key, owner.id, name)
  assert sessions.session_model(database, session_id: id)
    == Ok(Some(support.model))
  assert choose_with_token(context, key.secret, name, name, second)
    == #(412, "{\"error\":\"other_model\"}")
  let scope = "person/" <> owner.id
  assert task_models.pinned(database, scope, "chat", id)
    == Ok(Some(#(support.model, "operator")))
  let assert Ok(_) =
    task_models.configure_purpose(database, scope, "chat", Some(second), "new")
  let turn = claim(context, name, support.model)
  assert key_support.say(context, key, name, "later")
    == #(202, "{\"sequence\":2,\"replayed\":false}")
  assert sessions.session_model(database, session_id: id)
    == Ok(Some(support.model))
  key_support.revoke(context, key)
  assert pay(context, turn, support.model, "request")
    == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.count(sends) == 0
  support.drain(context)
}

pub fn not_even_a_replay_can_switch_the_model_test() -> Nil {
  use database <- support.with_database
  let config = settings()
  let assert Ok(Nil) = budget_setting.write(database, config)
  let context = context.build(database, config, None)
  let user = browser.sign_in(context)
  let name = support.fresh("choice")
  let say = fn(key, model) { send(context, user, name, key, model) }
  let before = budget(context)
  assert say("first", Some("missing"))
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert sessions.session_model(database, session_id: name) == Ok(None)
  assert budget(context) == before
  assert say("first", Some(second))
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  let other = #(412, "{\"error\":\"other_model\"}")
  assert say("first", Some(support.model)) == other
  assert say("next", Some(support.model)) == other
  assert say("first", Some(second))
    == #(202, "{\"sequence\":1,\"replayed\":true}")
  assert say("next", None) == #(202, "{\"sequence\":2,\"replayed\":false}")
  let later = context.build(database, settings(), None)
  let assert #(200, body) = support.read(later, name)
  assert support.text_of(body, "model") == second
  support.drain(later)
}

fn claim(context: Context, name: String, model: String) -> support.Turn {
  let #(key, body) = support.claim_until(context, name, 100)
  assert support.text_of(body, "model") == model
  case model == second {
    True -> {
      assert support.text_of(body, "model_profile") == "guided"
      assert json.parse(body, decode.at(["sees_images"], decode.bool))
        == Ok(True)
    }
    False -> {
      assert support.text_of(body, "model_profile") == "free"
    }
  }
  support.Turn(
    support.text_of(body, "turn_id"),
    support.text_of(body, "token"),
    key,
  )
}

fn pay(
  context: Context,
  turn: support.Turn,
  model: String,
  key: String,
) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    key,
    support.model_body(model),
  )
}

pub fn removing_the_model_fails_pending_and_live_turns_without_sending_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let removed =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  support.drain(removed)
  let context = context.build(database, settings(), None)
  let user = browser.sign_in(context)
  let pending = support.fresh("pending")
  let running = support.fresh("running")
  assert send(context, user, running, "r", Some(second)).0 == 202
  let turn = claim(context, running, second)
  assert send(context, user, pending, "p", Some(second)).0 == 202
  assert support.claim(removed, support.fresh("claim")).0 == 204
  let unavailable = #(409, "{\"error\":\"model_unavailable\"}")
  assert pay(removed, turn, second, "model-1") == unavailable
  use name <- list.each([pending, running])
  assert send(removed, user, name, "later", None) == unavailable
  let assert #(200, history) = support.read(removed, name)
  assert support.text_of(history, "model") == second
  assert string.contains(history, "\"code\":\"model_unavailable\"")
  assert support.count(sends) == 0
}

pub fn an_implicit_choice_cannot_send_restricted_data_to_another_route_test() -> Nil {
  use database <- support.with_database
  let config = settings()
  let assert Ok(Nil) = budget_setting.write(database, config)
  let sends = process.new_subject()
  let provider = fn(name) { support.provider(sends, name, fn() { Nil }) }
  let assert [studio] = config.additional_models
  let studio = model_setting.Model(..studio, provider: provider(second))
  let config = config.Config(..config, additional_models: [studio])
  let ctx = context.build(database, config, Some(provider(support.model)))
  let name = support.fresh("blind")
  let assert #(202, _) = support.message(ctx, name, name)
  let turn = claim(ctx, name, support.model)
  // Studio can see images, but the grant covers only the text-only first route.
  assert pay(ctx, turn, second, "switch")
    == #(403, "{\"error\":\"model_not_allowed\"}")
  let input =
    "{\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"a\",\"content\":\"a.png\",\"image\":\""
    <> string.repeat("0", 64)
    <> "\"}]}"
  let body = support.model_body_with(support.model, input)
  assert support.call(ctx, turn, turn.token, "model-calls", "image", body)
    == #(409, "{\"error\":\"images_not_allowed\"}")
  assert support.count(sends) == 0
  assert ctx.turn_costs([turn.id]) == Ok([])
  assert pay(ctx, turn, support.model, "text").0 == 200
  assert support.count(sends) == 1
  let assert Ok(_) = sessions.fail_turn(ctx.turns, turn.id, 1, "drained")
  Nil
}

pub fn two_routes_charge_the_budget_at_their_own_prices_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = Some(support.provider(sends, support.model, fn() { Nil }))
  let single = support.hub(database, provider)
  let config = settings()
  let assert [studio] = config.additional_models
  let other_sends = process.new_subject()
  let studio =
    model_setting.Model(
      ..studio,
      provider: support.provider(other_sends, second, fn() { Nil }),
    )
  let config = config.Config(..config, additional_models: [studio])
  let context = context.build(database, config, provider)
  let user = browser.sign_in(context)
  let name = support.fresh("studio")
  let local = support.fresh("local")
  let spent = fn() { budget(context).settled_micro }
  let before = spent()
  assert choose_with_token(
      context,
      support.access_token,
      local,
      "ask",
      support.model,
    ).0
    == 202
  let first = claim(context, local, support.model)
  assert pay(context, first, support.model, "model-1").0 == 200
  assert usage.turn_costs(database, [first.id])
    == Ok([#(first.id, usage.TurnCost(120, 0))])
  assert send(context, user, name, "ask", Some(second)).0 == 202
  let next = claim(context, name, second)
  assert support.call(context, next, next.token, "context", "prepare", [
      #("tools_bytes", json.int(20_000)),
    ])
    == #(409, "{\"error\":\"context_too_large\"}")
  assert support.call(context, next, next.token, "images", "image", [
      #("content", json.string("YQ==")),
    ])
    == #(422, "{\"error\":\"not_an_image\"}")
  assert pay(context, next, support.model, "wrong").0 == 403
  assert pay(context, next, second, "model-1").0 == 200
  assert pay(context, next, second, "model-2")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  assert support.count(sends) == 1
  assert support.count(other_sends) == 1
  assert usage.turn_costs(database, [next.id])
    == Ok([#(next.id, usage.TurnCost(340, 0))])
  assert spent() == before + 460
  let assert Ok(journal) = usage.spend(database, usage.ByTurn)
  assert list.contains(journal, usage.Spend(first.id, 1, 120, 0))
  assert list.contains(journal, usage.Spend(next.id, 1, 340, 0))
  let assert #(200, body) = support.read(single, name)
  assert support.text_of(body, "model") == second
  assert string.contains(body, "\"models\":[\"studio\"]")
  assert json.parse(body, decode.at(["cost", "settled_micro"], decode.int))
    == Ok(340)
  list.each([first, next], fn(turn) {
    let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, "drained")
    Nil
  })
}
