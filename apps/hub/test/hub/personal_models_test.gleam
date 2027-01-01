//// The personal tool must run a card here or refuse, never switch this chat.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/budget_setting
import hub/company_people
import hub/context.{type Context}
import hub/message_intake
import hub/model_choice_test
import hub/model_setting
import hub/model_setting_test
import hub/send_support
import hub/support
import hub/task_change_test
import models
import people
import task_assignments
import tasks

type Chat {
  Chat(context: Context, person: people.Person, turn: support.Turn)
}

fn chat(context: Context, person: people.Person, model: String) -> Chat {
  let question = support.fresh("plan")
  let assert Ok(id) =
    context.conversations.open(person.id, question, support.fresh("s"))
  let choice =
    message_intake.Choice(message_intake.Interactive(Some(model)), None, None)
  let assert Ok(_) =
    context.accept_with_choice(id, "ask", question, person.id, choice)
  let #(key, body) = support.claim_until(context, question, 1000)
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    )
  Chat(context, person, turn)
}

fn with_chat(run: fn(Chat) -> Nil) -> Nil {
  use db <- support.with_database
  let config = model_choice_test.settings()
  let assert Ok(Nil) = budget_setting.write(db, config)
  let ctx = context.build(db, config, None)
  let ctx = context.Context(..ctx, claim_seconds: 900)
  run(chat(ctx, company_people.someone(db, "Planner"), "studio"))
}

fn call(
  chat: Chat,
  key: String,
  action: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(chat.context, chat.turn, chat.turn.token, "tasks", key, [
    #("action", json.string(action)),
    ..fields
  ])
}

fn act(chat: Chat, action: String, task: String) -> #(Int, String) {
  call(chat, support.fresh("key"), action, [#("task", json.string(task))])
}

fn item(body: String, field: String) -> String {
  let assert Ok(value) =
    json.parse(body, decode.at(["task", field], decode.string))
  value
}

fn board(chat: Chat) -> String {
  "person/" <> chat.person.id
}

fn cards(chat: Chat) -> List(tasks.Task) {
  let assert Ok(tasks) = tasks.list(chat.context.tasks, board(chat))
  tasks
}

pub fn the_origin_is_the_bound_chat_not_the_operator_or_tool_input_test() -> Nil {
  use chat <- with_chat
  let request = [
    #("title", json.string("Plan")),
    #("chat_model", json.string(support.model)),
  ]
  let assert #(200, body) = call(chat, "add", "add", request)
  assert item(body, "model") == "studio"
  assert item(body, "model_source") == "chat"
  assert json.parse(body, decode.at(["task", "revision"], decode.int)) == Ok(0)
  let assert #(200, listed) = call(chat, "list", "list", [])
  assert json.parse(listed, decode.at(["models"], decode.list(decode.string)))
    == Ok([support.model, "studio"])
  assert !string.contains(listed, "studio-secret")
  assert !string.contains(listed, "studio.invalid")
  assert call(chat, "add", "add", [
      #("model", json.string(support.model)),
      ..request
    ])
    == #(409, "{\"error\":\"idempotency_key_reused\"}")
}

pub fn choose_clear_and_retry_cannot_change_a_running_attempt_test() -> Nil {
  use chat <- with_chat
  let assert #(200, made) =
    call(chat, "add", "add", [#("title", json.string("Do"))])
  let id = item(made, "id")
  let change = fn(key, model, revision) {
    call(chat, key, "model", [
      #("task", json.string(id)),
      #("model", model),
      #("revision", json.int(revision)),
    ])
  }
  assert change("unknown", json.string("unknown"), 0)
    == #(422, "{\"error\":\"invalid_model\"}")
  let other = json.string(support.model)
  let assert #(200, chosen) = change("edit", other, 0)
  assert item(chosen, "model") == support.model
  assert item(chosen, "model_source") == "card"
  assert change("edit", json.null(), 0)
    == #(409, "{\"error\":\"idempotency_key_reused\"}")
  assert call(chat, "missing", "model", [
      #("task", json.string(id)),
      #("revision", json.int(0)),
    ]).0
    == 422
  let assert #(200, cleared) = change("clear", json.null(), 0)
  assert item(cleared, "model_source") == "chat"
  assert item(cleared, "model") == "studio"
  assert change("edit", other, 0) == #(200, cleared)
  let assert #(200, started) = act(chat, "start", id)
  assert json.parse(started, decode.at(["task", "revision"], decode.int))
    == Ok(1)
  assert change("running", other, 1).0 == 409
}

pub fn a_wrong_chat_cannot_claim_finish_or_split_a_running_task_test() -> Nil {
  use here <- with_chat
  let request = [
    #("title", json.string("Prepare")),
    #("model", json.string(support.model)),
  ]
  let assert #(200, made) = call(here, "add", "add", request)
  let task = item(made, "id")
  let wrong = #(409, "{\"error\":\"task_model_mismatch\"}")
  assert act(here, "start", task) == wrong
  assert act(here, "done", task) == wrong
  let assert [card] = cards(here)
  assert card.status == tasks.Ready && card.claim_no == 0
  let assert #(200, _) =
    support.call(here.context, here.turn, here.turn.token, "fail", "fail", [
      #("code", json.string("interrupted")),
    ])
  let elsewhere = chat(here.context, here.person, support.model)
  let assert #(200, _) = act(elsewhere, "start", task)
  let assert #(200, _) =
    support.call(
      elsewhere.context,
      elsewhere.turn,
      elsewhere.turn.token,
      "fail",
      "fail",
      [#("code", json.string("interrupted"))],
    )
  let later = chat(here.context, here.person, "studio")
  assert act(later, "start", task) == wrong
  assert act(later, "done", task) == wrong
  assert call(later, "split", "add", [
      #("title", json.string("Part")),
      #("part_of", json.string(task)),
    ])
    == wrong
  let assert [card] = cards(later)
  assert card.status == tasks.Running && card.claim_no == 1
}

pub fn an_unset_or_removed_model_is_not_replaced_at_claim_test() -> Nil {
  use chat <- with_chat
  let id = support.fresh("bare")
  let assert Ok(_) =
    tasks.create(
      chat.context.tasks,
      board(chat),
      id,
      "Bare",
      "",
      task_assignments.no_review,
      [],
      None,
    )
  assert act(chat, "start", id) == #(409, "{\"error\":\"model_not_selected\"}")
  assert act(chat, "done", id) == #(409, "{\"error\":\"model_not_selected\"}")
  let assert #(200, made) =
    call(chat, "add", "add", [#("title", json.string("From chat"))])
  let task = item(made, "id")
  let removed =
    Chat(
      ..chat,
      context: context.Context(..chat.context, additional_models: []),
    )
  assert act(removed, "start", task)
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert act(removed, "done", task)
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert list.all(cards(chat), fn(card) { card.claim_no == 0 })
}

/// A spare's completion can ask to start an unbound card. The session still
/// names the primary, but the last paid request was not on that model.
pub fn a_spare_cannot_take_work_for_the_chats_primary_model_test() -> Nil {
  use env <- with_spare
  let here =
    chat(env, company_people.someone(env.database, "Planner"), support.model)
  let assert #(200, made) =
    call(here, "add", "add", [#("title", json.string("Run"))])
  let assert #(200, body) = ask_model(here)
  assert support.text_of(body, "output") == "spare"
  assert act(here, "start", item(made, "id"))
    == #(409, "{\"error\":\"task_model_mismatch\"}")
  let assert [untouched] = cards(here)
  assert untouched.claim_no == 0
}

fn ask_model(here: Chat) -> #(Int, String) {
  support.call(
    here.context,
    here.turn,
    here.turn.token,
    "model-calls",
    "model-1",
    support.model_body(support.model),
  )
}

pub fn a_continuing_turn_cannot_buy_a_spare_for_a_live_claim_test() -> Nil {
  continue_work("start")
}

pub fn a_checkout_cannot_continue_a_live_claim_on_a_spare_test() -> Nil {
  continue_work("checkout")
}

fn continue_work(action: String) -> Nil {
  use env <- with_spare
  let person = company_people.someone(env.database, "Planner")
  let #(session, first) = task_change_test.start(env, person.id)
  let task = task_change_test.running(env, first)
  let assert #(200, _) =
    support.call(env, first, first.token, "fail", "fail", [
      #("code", json.string("engine_died")),
    ])
  let assert Ok(_) =
    env.accept_message(session, "again", "Compare " <> session, person.id)
  let second = Chat(env, person, send_support.resume(env, session))
  let elsewhere = chat(env, person, support.model)
  assert act(elsewhere, "checkout", task).0 != 200
  let resume = act(second, action, task)
  // The primary named no wait, so the turn sleeps. A bought spare would answer
  // 200.
  assert ask_model(second) == #(409, "{\"error\":\"models_cooling\"}")
  assert resume.0 == 200
  let assert [running] = cards(second)
  assert running.claim_no == 1
}

fn with_spare(run: fn(Context) -> Nil) -> Nil {
  use db <- support.with_database
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert Ok(Nil) = budget_setting.write(db, config)
  let primary =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Refused(429, models.NotAsked)))
    })
  let spare =
    models.provider(fn(_) { Ok(models.Answer("local", "spare", 100, 10, 0, 0)) })
  let assert Ok(retry) = models.retry_policy(3, 1, 1000, 620_000)
  let assert [other] = config.additional_models
  let env =
    context.Context(
      ..context.build(db, config, Some(primary)),
      additional_models: [model_setting.Model(..other, provider: spare)],
      retry:,
      claim_seconds: 900,
    )
  run(env)
}

pub fn the_whole_plan_and_its_model_are_one_repeatable_request_test() -> Nil {
  use chat <- with_chat
  let plan = fn(key, model, titles) {
    let cards =
      json.array(titles, fn(title) {
        json.object([#("title", json.string(title))])
      })
    call(chat, key, "plan", [#("model", json.string(model)), #("cards", cards)])
  }
  assert plan("bad", "unknown", ["a"]).0 == 422
  assert plan("empty", "studio", []).0 == 422
  assert plan("too-many", "studio", list.repeat("Task", 51)).0 == 422
  assert plan("partial", "studio", ["valid", ""]).0 == 422
  assert cards(chat) == []
  let titles = ["First", "Second"]
  let assert #(200, made) = plan("plan", support.model, titles)
  let read = fn(key) {
    json.parse(
      made,
      decode.at(["tasks"], decode.list(decode.at([key], decode.string))),
    )
  }
  assert read("title") == Ok(titles)
  assert read("model") == Ok([support.model, support.model])
  assert read("model_source") == Ok(["card", "card"])
  assert plan("plan", support.model, titles) == #(200, made)
  let reused = #(409, "{\"error\":\"idempotency_key_reused\"}")
  assert plan("plan", "studio", titles) == reused
  assert plan("plan", support.model, ["First"]) == reused
  assert plan("plan", support.model, ["First", "Second", "Third"]) == reused
  assert list.length(cards(chat)) == 2
}
