//// Recovery is an explicit owner choice, not a fallback at the next claim.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/option.{None, Some}
import hub/api_session_support as browser
import hub/budget_setting
import hub/context.{type Context}
import hub/message_intake
import hub/model_choice_test
import hub/support
import hub/team_board_support as board
import task_models
import tasks

fn turn(ctx: Context, person: String, model: String) -> support.Turn {
  let question = support.fresh("work")
  let assert Ok(id) =
    ctx.conversations.open(person, question, support.fresh("session"))
  let choice =
    message_intake.Choice(message_intake.Interactive(Some(model)), None, None)
  let assert Ok(_) = ctx.accept_with_choice(id, "ask", question, person, choice)
  let #(key, body) = support.claim_until(ctx, question, 1000)
  support.Turn(
    support.text_of(body, "turn_id"),
    support.text_of(body, "token"),
    key,
  )
}

pub fn the_owner_can_retry_an_expired_card_after_its_model_retires_test() -> Nil {
  use db <- support.with_database
  let config = model_choice_test.settings()
  let assert Ok(Nil) = budget_setting.write(db, config)
  let #(ctx, user, person) =
    browser.company(context.build(db, config, None), "Planner")
  let offered = context.Context(..ctx, claim_seconds: 900)
  let first = turn(offered, person, "studio")
  let assert #(200, made) =
    support.call(offered, first, first.token, "tasks", "add", [
      #("action", json.string("add")),
      #("title", json.string("Draft")),
    ])
  let id = board.text(made, ["task", "id"])
  let start = fn(ctx, turn: support.Turn, key) {
    support.call(ctx, turn, turn.token, "tasks", key, [
      #("action", json.string("start")),
      #("task", json.string(id)),
    ])
  }
  let assert #(200, started) = start(offered, first, "start")
  assert board.text(started, ["task", "model"]) == "studio"
  let assert #(200, _) =
    support.call(offered, first, first.token, "fail", "fail", [
      #("code", json.string("interrupted")),
    ])
  let retired = context.Context(..offered, additional_models: [])
  let path = "/api/v1/board/" <> id
  let choose = fn(model) {
    support.post(path <> "/model", "", "change", [
      #("model", json.string(model)),
      #("revision", json.int(1)),
    ])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
    |> support.send(retired, _)
  }
  assert choose(support.model) == #(409, "{\"error\":\"not_allowed\"}")
  let assert Ok(_) = tasks.heartbeat(ctx.tasks, "person/" <> person, id, 1, 1)
  process.sleep(1100)
  let next = turn(retired, person, support.model)
  assert start(retired, next, "wrong")
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert choose("studio") == #(422, "{\"error\":\"invalid_model\"}")
  let get = fn(path) {
    let assert #(200, body) =
      support.send(retired, browser.ask(user, http.Get, path))
    body
  }
  let expired = fn() {
    let flag = decode.at(["lease_expired"], decode.bool)
    json.parse(get("/api/v1/board"), decode.at(["tasks"], decode.list(flag)))
  }
  assert expired() == Ok([True])
  let assert #(200, _) = choose(support.model)
  assert expired() == Ok([False])
  let assert #(200, retry) = start(retired, next, "retry")
  assert board.text(retry, ["task", "model"]) == support.model
  assert json.parse(retry, decode.at(["task", "lease_expired"], decode.bool))
    == Ok(False)
  let model = decode.at(["model"], decode.string)
  let attempts = decode.at(["attempts"], decode.list(model))
  assert json.parse(get(path <> "/attempts"), attempts)
    == Ok(["studio", support.model])
  assert task_models.for_turn(db, first.id) == Ok(Some(Some("studio")))
  assert task_models.for_turn(db, next.id) == Ok(Some(Some(support.model)))
}
