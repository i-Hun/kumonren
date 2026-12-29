//// The personal agent creates cards through its own live chat, not the web API.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/question_support
import hub/support
import hub/task_delivery
import task_assignments
import task_threads
import tasks

type Chat {
  Chat(
    context: Context,
    owner: String,
    board: String,
    session: String,
    turn: support.Turn,
  )
}

fn chat(context: Context) -> Chat {
  let person = company_people.someone(context.database, "Owner")
  let question = support.fresh("plan")
  let assert Ok(session) =
    context.conversations.open(person.id, question, support.fresh("s"))
  let assert Ok(_) = context.accept_message(session, "ask", question, person.id)
  let #(key, body) = support.claim_until(context, question, 1000)
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    )
  // The person decides about the cards.
  question_support.person_is_asked(context, turn)
  Chat(context, person.id, "person/" <> person.id, session, turn)
}

fn call(
  chat: Chat,
  action: String,
  key: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(chat.context, chat.turn, chat.turn.token, "tasks", key, [
    #("action", json.string(action)),
    ..fields
  ])
}

fn act(chat: Chat, action: String, id: String) -> #(Int, String) {
  call(chat, action, support.fresh("key"), [#("task", json.string(id))])
}

fn add(
  chat: Chat,
  key: String,
  who: String,
  waits: List(String),
) -> #(Int, String) {
  call(chat, "add", key, [
    #("title", json.string(key)),
    #("assignee", json.string(who)),
    #("waits_for", json.array(waits, json.string)),
  ])
}

fn id(reply: #(Int, String)) -> String {
  let assert #(200, body) = reply
  let assert Ok(id) = json.parse(body, decode.at(["task", "id"], decode.string))
  id
}

pub fn a_chat_cannot_create_personal_cards_with_team_review_directives_test() -> Nil {
  use db <- support.with_database
  let chat = chat(support.hub(db, None))
  use body <- list.each(["[evidence-required]", "[agent-review]\r\n{}"])
  let fields = [#("title", json.string("Check")), #("body", json.string(body))]
  assert call(chat, "add", support.fresh("key"), [
      #("assignee", json.string("agent")),
      ..fields
    ]).0
    == 422
  assert call(chat, "add", support.fresh("key"), fields).0 == 422
  assert call(chat, "plan", support.fresh("key"), [
      #("cards", json.array([fields], json.object)),
    ]).0
    == 422
  assert tasks.list(chat.context.tasks, chat.board) == Ok([])
}

pub fn a_chat_can_hand_off_linked_work_without_claiming_it_test() -> Nil {
  use db <- support.with_database
  let home = support.hub(db, None)
  let chat = chat(Context(..home, autonomy: autonomy.Read))
  let idea = id(add(chat, "idea", "draft", []))
  let mine = id(add(chat, "mine", "me", []))
  let reply = add(chat, "report", "agent", [idea, mine])
  let report = id(reply)
  assert add(chat, "report", "agent", [mine, idea]) == reply
  assert add(chat, "report", "draft", [mine, idea]).0 == 409
  assert add(chat, "report", "agent", [mine]).0 == 409
  let get = fn(id) {
    let assert Ok(task) = tasks.get(home.tasks, chat.board, id)
    task
  }
  assert get(idea).assignee == Some("draft")
  assert get(mine).assignee == Some(chat.owner)
  let card = get(report)
  assert card.assignee == Some("agent")
  assert card.status == tasks.Todo && card.claim_no == 0
  assert card.acceptance == task_assignments.needs_review
  assert card.model == Some(support.model)
  assert list.contains(card.parents, mine) && list.contains(card.parents, idea)
  let assert #(200, body) = call(chat, "list", "all", [])
  let assignee = decode.at(["assignee"], decode.string)
  let assert Ok(people) =
    json.parse(body, decode.at(["tasks"], decode.list(assignee)))
  assert list.contains(people, "agent") && list.contains(people, "draft")
  assert list.contains(people, "me")
}

pub fn a_chat_cannot_choose_another_person_or_link_or_read_their_card_test() -> Nil {
  use db <- support.with_database
  let home = support.hub(db, None)
  let first = chat(home)
  let other = chat(home)
  let private = id(add(first, "secret", "me", []))
  assert act(other, "read", private).0 == 404
  assert add(other, "link", "agent", [private]).0 == 404
  assert add(other, "assign", first.owner, []).0 == 422
  assert tasks.list(home.tasks, other.board) == Ok([])
}

pub fn a_chat_plan_cannot_change_an_assigned_card_even_indirectly_test() -> Nil {
  use db <- support.with_database
  let home = support.hub(db, None)
  let chat = chat(home)
  let plan = id(call(chat, "add", "plan", [#("title", json.string("Plan"))]))
  let waiting = id(add(chat, "later", "agent", [plan]))
  assert act(chat, "drop", plan).0 == 409
  let assert Ok(unchanged) = tasks.get(home.tasks, chat.board, waiting)
  assert unchanged.parents == [plan] && unchanged.status == tasks.Todo
  let assert Ok(plan) = tasks.get(home.tasks, chat.board, plan)
  assert plan.assignee == None && plan.status == tasks.Ready
  use who <- list.each(["draft", "agent", "me"])
  let card = id(add(chat, who, who, []))
  assert call(chat, "add", "split", [
      #("title", json.string("Part")),
      #("part_of", json.string(card)),
    ]).0
    == 409
  assert call(chat, "model", "switch", [
      #("task", json.string(card)),
      #("model", json.string(support.model)),
      #("revision", json.int(0)),
    ]).0
    == 409
  list.each(["start", "done"], fn(action) {
    assert act(chat, action, card).0 == 409
  })
  let assert Ok(task) = tasks.get(home.tasks, chat.board, card)
  assert task.status == tasks.Ready && task.claim_no == 0 && task.parents == []
  // A card that has not started may be taken off the plan.
  assert act(chat, "drop", card).0 == 200
  let assert Ok(task) = tasks.get(home.tasks, chat.board, card)
  assert task.status == tasks.Cancelled
}

pub fn even_the_bound_chat_must_hand_off_through_turn_settlement_test() -> Nil {
  use db <- support.with_database
  let home = support.hub(db, None)
  let chat = chat(Context(..home, autonomy: autonomy.Reversible))
  let card = id(add(chat, "publish", "agent", []))
  let assert Ok(_) =
    tasks.claim(
      home.tasks,
      chat.board,
      card,
      "agent/" <> chat.owner,
      support.fresh("claim"),
      300,
      Some("agent"),
    )
  let run =
    task_threads.Run(
      chat.board,
      card,
      1,
      chat.session,
      chat.turn.id,
      chat.owner,
    )
  assert task_threads.bind(db, run) == Ok(True)
  list.each(["checkout", "done", "drop"], fn(action) {
    assert act(chat, action, card).0 == 409
  })
  let assert Ok(current) = tasks.get(home.tasks, chat.board, card)
  assert current.status == tasks.Running
  let assert Ok(_) =
    tasks.finish(home.tasks, chat.board, card, 1, Some("Checked totals"))
  let assert Ok(_) =
    task_delivery.change(
      home,
      chat.board,
      card,
      chat.owner,
      "key",
      "add",
      support.fresh("comment"),
      "Please include May",
    )
  let assert #(200, body) = act(chat, "read", card)
  assert json.parse(body, decode.at(["task", "status"], decode.string))
    == Ok("review")
  let note = decode.at(["text"], decode.string)
  assert json.parse(body, decode.at(["comments"], decode.list(note)))
    == Ok(["Please include May"])
  let summary = decode.at(["result"], decode.string)
  assert json.parse(body, decode.at(["attempts"], decode.list(summary)))
    == Ok(["Checked totals"])
}
