import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/budget_setting
import hub/company_people
import hub/config
import hub/context
import hub/model_choice_test
import hub/model_setting
import hub/purpose
import hub/support
import hub/team_board_support as board
import hub/trigger_loop_test
import people
import sessions
import task_models
import usage_requests

pub fn team_edit_requires_publish_and_binds_retries_test() -> Nil {
  use world <- board.with_world
  let path = "/api/v1/teams/" <> world.team <> "/model-purposes"
  let put = fn(kind, name, key) {
    board.post(world, path, key, [
      #("purpose", json.string(kind)),
      #("model", json.string(name)),
    ])
  }
  let assert #(200, member) = board.get(world, path)
  assert string.contains(member, "\"can_edit\":false")
  assert put("judge", support.model, "choose").0 == 403
  company_people.lead(
    world.database,
    world.admin,
    world.team,
    people.local_user.id,
  )
  assert put("judge", "unknown", "choose").0 == 422
  assert put("untrusted role", support.model, "choose").0 == 422
  assert put("subagent", support.model, "choose").0 == 200
  assert put("judge", support.model, "choose").0 == 409
  let assert #(200, again) = put("subagent", support.model, "choose")
  assert string.contains(again, "\"replayed\":true")
  let assert #(200, settings) = board.get(world, path)
  assert string.contains(
    settings,
    "\"purpose\":\"specialist\",\"model\":null,\"effective_model\":\"synthetic-model\",\"source\":\"subagent\"",
  )
}

pub fn setup_is_not_a_chat_model_test() -> Nil {
  assert purpose.chat_default([], []) == None
  assert purpose.chat_default([], ["connect-a-model"]) == None
  assert purpose.chat_default([], ["connect-a-model", "z", "a"])
    == Some(purpose.Choice("z", "operator"))
  assert purpose.chat_default([#("chat", "retired")], ["z", "a"])
    == Some(purpose.Choice("retired", "chat"))
}

pub fn one_available_model_is_used_only_when_chat_is_unset_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  let name = support.fresh("sole")
  assert support.message(ctx, name, name).0 == 202
  let #(_, claim) = support.claim_until(ctx, name, 100)
  assert support.text_of(claim, "model") == support.model
  let user = browser.sign_in(ctx)
  let assert #(200, settings) =
    support.send(ctx, browser.ask(user, http.Get, "/api/v1/model-purposes"))
  assert string.contains(
    settings,
    "\"purpose\":\"chat\",\"model\":null,\"effective_model\":\"synthetic-model\",\"source\":\"operator\"",
  )
}

pub fn first_browser_sends_record_the_team_choice_at_acceptance_even_on_retry_test() -> Nil {
  use world <- board.without_model
  let scope = "team/" <> world.team
  let sent = process.new_subject()
  let ctx =
    context.Context(
      ..world.context,
      provider: Some(support.provider(sent, support.model, fn() { Nil })),
    )
  let user = browser.sign_in(ctx)
  let configure = fn(model) {
    let assert Ok(_) =
      task_models.configure_purpose(
        world.database,
        scope,
        "chat",
        model,
        support.fresh("setting"),
      )
    Nil
  }
  let check = fn(source, choice, after) {
    let name = support.fresh(source)
    let path =
      "/api/v1/teams/" <> world.team <> "/sessions/" <> name <> "/messages"
    let send = fn() {
      support.post(path, "", "first", [#("text", json.string(name)), ..choice])
      |> browser.with_cookie(user.cookie)
      |> browser.with_key(user.form_key)
      |> support.send(ctx, _)
    }
    assert send() == #(202, "{\"sequence\":1,\"replayed\":false}")
    configure(after)
    assert send() == #(202, "{\"sequence\":1,\"replayed\":true}")
    let #(turn, _) = board.engine_takes(world, name)
    assert support.call(
        ctx,
        turn,
        turn.token,
        "model-calls",
        "model-1",
        support.model_body(support.model),
      ).0
      == 200
    let assert Ok([paid, ..]) = usage_requests.operations(world.database, scope)
    assert paid.request_id == turn.id <> "/model-1"
    assert paid.purpose == "chat"
    assert paid.source == source
    assert paid.actual_model == Some(support.model)
    board.complete(world, turn, "{\"text\":\"Done\"}")
  }
  check("operator", [], Some(support.model))
  check("chat", [], Some("retired"))
  check("explicit", [#("model", json.string(support.model))], None)
  assert support.count(sent) == 3
}

pub fn an_explicit_chat_setting_is_pinned_and_only_the_answering_provider_costs_test() -> Nil {
  use db <- support.with_database
  let sends = process.new_subject()
  let other = process.new_subject()
  let provider = Some(support.provider(sends, support.model, fn() { Nil }))
  let primary = support.hub(db, provider)
  let name = support.fresh("choice")
  let config = model_choice_test.settings()
  let assert [studio] = config.additional_models
  let studio =
    model_setting.Model(
      ..studio,
      provider: support.provider(other, "studio", fn() { Nil }),
    )
  let ctx =
    context.build(
      db,
      config.Config(..config, additional_models: [studio]),
      provider,
    )
  let user = browser.sign_in(ctx)
  let path = "/api/v1/model-purposes"
  let choose = fn(model) {
    support.post(path, "", support.fresh("change"), [
      #("purpose", json.string("chat")),
      #("model", model),
    ])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
    |> support.send(ctx, _)
  }
  assert choose(json.string("studio")).0 == 200
  assert support.message(primary, name, name)
    == #(409, "{\"error\":\"model_unavailable\"}")
  let assert #(200, preview) =
    support.send(primary, browser.ask(user, http.Get, path))
  assert string.contains(
    preview,
    "\"purpose\":\"chat\",\"model\":\"studio\",\"effective_model\":\"studio\",\"source\":\"chat\"",
  )
  assert sessions.session_model(db, name) == Ok(None)
  assert support.message(ctx, name, name).0 == 202
  assert choose(json.null()).0 == 200
  let #(key, body) = support.claim_until(ctx, name, 100)
  assert support.text_of(body, "model") == "studio"
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    )
  let ask = fn() {
    support.call(
      ctx,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body("studio"),
    )
  }
  assert ask().0 == 200
  assert ask().0 == 200
  let assert #(200, report) =
    support.send(ctx, browser.ask(user, http.Get, path))
  assert string.contains(
    report,
    "\"actual_model\":\"studio\",\"cost_micro\":340",
  )
  assert string.contains(report, turn.id <> "/model-1")
  assert string.contains(report, "\"purpose\":\"chat\",\"source\":\"chat\"")
  assert support.count(sends) == 0
  assert support.count(other) == 1
  let assert Ok(_) = sessions.fail_turn(ctx.turns, turn.id, 1, "drained")
  assert sessions.session_model(db, name) == Ok(Some("studio"))
}

pub fn a_scheduled_agent_keeps_the_chosen_model_until_it_answers_test() -> Nil {
  use db <- support.with_database
  let config = model_choice_test.settings()
  let assert Ok(Nil) = budget_setting.write(db, config)
  let sends = process.new_subject()
  let other = process.new_subject()
  let assert [studio] = config.additional_models
  let studio =
    model_setting.Model(
      ..studio,
      provider: support.provider(other, "studio", fn() { Nil }),
    )
  let config = config.Config(..config, additional_models: [studio])
  let ctx =
    context.build(
      db,
      config,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  let key = support.fresh("schedule")
  let set = fn(model, key) {
    let assert Ok(_) =
      task_models.configure_purpose(db, "person/local", "scheduled", model, key)
    Nil
  }
  set(Some("studio"), key)
  let text = trigger_loop_test.scheduled_prompt(ctx)
  set(None, key <> "-clear")
  let #(key, claim) = support.claim_until(ctx, text, 100)
  assert support.text_of(claim, "model") == "studio"
  let turn =
    support.Turn(
      support.text_of(claim, "turn_id"),
      support.text_of(claim, "token"),
      key,
    )
  assert support.call(
      ctx,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body("studio"),
    ).0
    == 200
  assert support.count(sends) == 0
  assert support.count(other) == 1
  let assert Ok([paid, ..]) = usage_requests.operations(db, "person/local")
  assert paid.request_id == turn.id <> "/model-1"
  assert paid.purpose == "scheduled"
  assert paid.source == "scheduled"
  assert paid.actual_model == Some("studio")
  assert paid.cost_micro == Some(340)
  let assert Ok(_) = sessions.fail_turn(ctx.turns, turn.id, 1, "drained")
  Nil
}
