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
import hub/company_people
import hub/config
import hub/context.{type Context}
import hub/key_support
import hub/model_setting
import hub/support
import sessions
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
  ctx: Context,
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
  |> support.send(ctx, _)
}

pub fn only_names_are_advertised_test() -> Nil {
  use db <- support.with_database
  let ctx = context.build(db, settings(), None)
  let request = browser.ask(browser.sign_in(ctx), http.Get, "/api/v1/agents")
  let assert #(200, body) = support.send(ctx, request)
  assert json.parse(body, decode.at(["models"], decode.list(decode.string)))
    == Ok([support.model, second])
  assert !string.contains(body, "studio-secret")
  assert !string.contains(body, "studio.invalid")
}

fn budget(ctx: Context) -> usage.Budget {
  let assert Ok(Some(current)) =
    usage.budget(ctx.db, context.account, context.period)
  current
}

fn choose_with_token(
  ctx: Context,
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
  |> support.send(ctx, _)
}

pub fn the_local_token_cannot_skip_the_first_choice_test() -> Nil {
  use db <- support.with_database
  let config = settings()
  let assert Ok(Nil) = context.set_budget(db, config)
  let ctx = context.build(db, config, None)
  let name = support.fresh("local")
  let before = budget(ctx)
  assert support.message(ctx, name, name)
    == #(409, "{\"error\":\"model_not_selected\"}")
  assert sessions.session_model(db, session_id: name) == Ok(None)
  assert budget(ctx) == before
  assert choose_with_token(ctx, support.access_token, name, "r-1", second)
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  assert sessions.session_model(db, session_id: name) == Ok(Some(second))
  support.drain(ctx)
}

pub fn a_program_key_cannot_skip_the_first_choice_test() -> Nil {
  use db <- support.with_database
  let config = settings()
  let assert Ok(Nil) = context.set_budget(db, config)
  let ctx = context.build(db, config, None)
  let owner = company_people.someone(db, "Ann")
  let key = key_support.key(ctx, owner.id)
  let before = budget(ctx)
  let name = support.fresh("program")
  assert key_support.say(ctx, key, name, name)
    == #(409, "{\"error\":\"model_not_selected\"}")
  let id = key_support.session(ctx, key, owner.id, name)
  assert sessions.session_model(db, session_id: id) == Ok(None)
  assert budget(ctx) == before
  assert choose_with_token(ctx, key.secret, name, name, second)
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  assert sessions.session_model(db, session_id: id) == Ok(Some(second))
  assert key_support.say(ctx, key, name, "later")
    == #(202, "{\"sequence\":2,\"replayed\":false}")
  support.drain(ctx)
}

pub fn a_choice_is_required_and_even_a_replay_cannot_switch_it_test() -> Nil {
  use db <- support.with_database
  let config = settings()
  let assert Ok(Nil) = context.set_budget(db, config)
  let ctx = context.build(db, config, None)
  let user = browser.sign_in(ctx)
  let name = support.fresh("choice")
  let say = fn(key, model) { send(ctx, user, name, key, model) }
  let before = budget(ctx)
  assert say("first", None) == #(409, "{\"error\":\"model_not_selected\"}")
  assert sessions.session_model(db, session_id: name) == Ok(None)
  assert budget(ctx) == before
  assert say("first", Some("missing"))
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert say("first", Some(second))
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  let other = #(412, "{\"error\":\"other_model\"}")
  assert say("first", Some(support.model)) == other
  assert say("next", Some(support.model)) == other
  assert say("first", Some(second))
    == #(202, "{\"sequence\":1,\"replayed\":true}")
  assert say("next", None) == #(202, "{\"sequence\":2,\"replayed\":false}")
  let later = context.build(db, settings(), None)
  let assert #(200, body) = support.read(later, name)
  assert support.text_of(body, "model") == second
  support.drain(later)
}

fn claim(ctx: Context, name: String, model: String) -> support.Turn {
  let #(key, body) = support.claim_until(ctx, name, 100)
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
  ctx: Context,
  turn: support.Turn,
  model: String,
  key: String,
) -> #(Int, String) {
  support.call(
    ctx,
    turn,
    turn.token,
    "model-calls",
    key,
    support.model_body(model),
  )
}

pub fn removing_the_model_fails_pending_and_live_turns_without_sending_test() -> Nil {
  use db <- support.with_database
  let sends = process.new_subject()
  let removed =
    support.hub(db, Some(support.provider(sends, support.model, fn() { Nil })))
  support.drain(removed)
  let ctx = context.build(db, settings(), None)
  let user = browser.sign_in(ctx)
  let pending = support.fresh("pending")
  let running = support.fresh("running")
  assert send(ctx, user, running, "r", Some(second)).0 == 202
  let turn = claim(ctx, running, second)
  assert send(ctx, user, pending, "p", Some(second)).0 == 202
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

pub fn two_routes_charge_the_budget_at_their_own_prices_test() -> Nil {
  use db <- support.with_database
  let sends = process.new_subject()
  let provider = Some(support.provider(sends, support.model, fn() { Nil }))
  let single = support.hub(db, provider)
  let config = settings()
  let assert [studio] = config.additional_models
  let other_sends = process.new_subject()
  let studio =
    model_setting.Model(
      ..studio,
      provider: support.provider(other_sends, second, fn() { Nil }),
    )
  let config = config.Config(..config, additional_models: [studio])
  let ctx = context.build(db, config, provider)
  let user = browser.sign_in(ctx)
  let name = support.fresh("studio")
  let local = support.fresh("local")
  let spent = fn() { budget(ctx).settled_micro }
  let before = spent()
  assert choose_with_token(
      ctx,
      support.access_token,
      local,
      "ask",
      support.model,
    ).0
    == 202
  let first = claim(ctx, local, support.model)
  assert pay(ctx, first, support.model, "model-1").0 == 200
  assert usage.turn_costs(db, [first.id])
    == Ok([#(first.id, usage.TurnCost(120, 0))])
  assert send(ctx, user, name, "ask", Some(second)).0 == 202
  let next = claim(ctx, name, second)
  assert support.call(ctx, next, next.token, "context", "prepare", [
      #("tools_bytes", json.int(10_000)),
    ])
    == #(409, "{\"error\":\"context_too_large\"}")
  assert support.call(ctx, next, next.token, "images", "image", [
      #("content", json.string("YQ==")),
    ])
    == #(422, "{\"error\":\"not_an_image\"}")
  assert pay(ctx, next, support.model, "wrong").0 == 403
  assert pay(ctx, next, second, "model-1").0 == 200
  assert pay(ctx, next, second, "model-2")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  assert support.count(sends) == 1
  assert support.count(other_sends) == 1
  assert usage.turn_costs(db, [next.id])
    == Ok([#(next.id, usage.TurnCost(340, 0))])
  assert spent() == before + 460
  let assert Ok(journal) = usage.spend(db, usage.ByTurn)
  assert list.contains(journal, usage.Spend(first.id, 1, 120, 0))
  assert list.contains(journal, usage.Spend(next.id, 1, 340, 0))
  let assert #(200, body) = support.read(single, name)
  assert support.text_of(body, "model") == second
  assert string.contains(body, "\"models\":[\"studio\"]")
  assert json.parse(body, decode.at(["cost", "settled_micro"], decode.int))
    == Ok(340)
  list.each([first, next], fn(turn) {
    let assert Ok(_) = sessions.fail_turn(ctx.turns, turn.id, 1, "drained")
    Nil
  })
}
