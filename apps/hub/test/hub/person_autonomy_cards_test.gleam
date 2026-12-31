//// The run of a personal card follows the mode of the conversation that made
//// the card, and its history shows what the agent decided.

import autonomy_ceiling
import autonomy_store
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/gateway
import hub/openapi.{Text} as doc
import hub/send_support
import hub/support.{type Turn}
import hub/team_board/personal
import hub/team_board/settle
import hub/team_board/stuck_state
import person_autonomy
import pog
import storage
import tasks
import wisp/simulate

type Owner {
  Owner(context: Context, browser: browser.Browser, id: String)
}

fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use db <- support.with_database
  let receiver = fn(_) { Ok("delivered") }
  let hub =
    Context(
      ..support.with_sandboxes(support.hub(db, None)),
      autonomy: autonomy.Full,
      send: Some(gateway.Gateway("http://receiver/send", receiver)),
    )
  let #(signed_in, user, id) = browser.company(hub, "Owner")
  let assert Some(provider) = signed_in.company
  let context = company_people.hub_of(signed_in, provider)
  support.drain(context)
  run(Owner(context, user, id))
  support.drain(context)
}

/// Makes a card for the agent in a new conversation, which gets this mode, and
/// starts its run. Gives the card and the turn of the run.
fn running(
  owner: Owner,
  mode: person_autonomy.ConversationMode,
) -> #(String, Turn) {
  let name = support.fresh("chat")
  let title = support.fresh("card")
  let request =
    browser.message(owner.browser, name, name)
    |> browser.with_key(owner.browser.form_key)
  let assert #(202, _) = support.send(owner.context, request)
  let turn = turns.take(owner.context, name).0
  let assert #(200, added) =
    support.call(
      owner.context,
      turn,
      turn.token,
      "tasks",
      support.fresh("call"),
      list.map(
        [
          #("action", "add"),
          #("title", title),
          #("body", "Goal of " <> title),
          #("assignee", "agent"),
        ],
        fn(field) { #(field.0, json.string(field.1)) },
      ),
    )
  let assert Text(id) = doc.at(doc.parse(added), ["task", "id"])
  set_mode(owner, id, mode)
  turns.finish(owner.context, turn, "Added")
  personal.dispatch(owner.context)
  #(id, turns.take(owner.context, title).0)
}

fn set_mode(
  owner: Owner,
  card: String,
  mode: person_autonomy.ConversationMode,
) -> Nil {
  let assert Ok(pog.Returned(_, [session_id])) =
    pog.query("select session_id from tasks.origin where task_id = $1")
    |> pog.parameter(pog.text(card))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(owner.context.database)
  put_mode(owner, session_id, mode)
}

fn put_mode(
  owner: Owner,
  session_id: String,
  mode: person_autonomy.ConversationMode,
) -> Nil {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(
      owner.context.database,
      autonomy_store.NotStored,
    )
    autonomy_store.set_conversation(
      tx,
      person: owner.id,
      session_id:,
      value: Some(person_autonomy.Conversation(mode:, quote: None)),
    )
  }
  Nil
}

fn send(owner: Owner, turn: Turn) -> #(Int, String) {
  send_support.send(owner.context, turn, "c1", send_support.arguments)
}

fn history(owner: Owner, id: String) -> String {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/board/" <> id)
  let assert #(200, body) = support.send(owner.context, request)
  body
}

pub fn a_run_asks_when_the_creating_conversation_does_test() -> Nil {
  use owner <- with_owner
  let #(id, turn) = running(owner, person_autonomy.AskAboutAll)
  assert send(owner, turn) == send_support.waiting
  assert !string.contains(history(owner, id), "agent_decision")
}

pub fn a_decision_of_the_agent_is_in_the_history_of_the_card_test() -> Nil {
  use owner <- with_owner
  let mode = person_autonomy.Chosen(person_autonomy.Yolo)
  let #(id, turn) = running(owner, mode)
  assert send_support.content(send(owner, turn)) == "delivered"
  // A repeat answers from the record and decides nothing again.
  assert send_support.content(send(owner, turn)) == "delivered"
  let history = history(owner, id)
  assert list.length(string.split(history, "\"agent_decision\"")) == 2
}

/// A conversation that works, with the name of its turn.
fn chat(owner: Owner) -> Turn {
  let name = support.fresh("chat")
  let request =
    browser.message(owner.browser, name, name)
    |> browser.with_key(owner.browser.form_key)
  let assert #(202, _) = support.send(owner.context, request)
  turns.take(owner.context, name).0
}

fn tasks_tool(
  owner: Owner,
  turn: Turn,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(
    owner.context,
    turn,
    turn.token,
    "tasks",
    support.fresh("call"),
    fields,
  )
}

fn add(
  owner: Owner,
  turn: Turn,
  more: List(#(String, json.Json)),
) -> #(Int, String) {
  tasks_tool(owner, turn, [
    #("action", json.string("add")),
    #("title", json.string(support.fresh("card"))),
    #("body", json.string("Goal")),
    ..more
  ])
}

fn id_of(added: #(Int, String)) -> String {
  let assert #(200, body) = added
  let assert Text(id) = doc.at(doc.parse(body), ["task", "id"])
  id
}

/// A conversation with this mode and a card of the agent that has not started:
/// it waits for a card of the person.
fn waiting(
  owner: Owner,
  mode: person_autonomy.ConversationMode,
) -> #(Turn, String) {
  let turn = chat(owner)
  let blocker = id_of(add(owner, turn, [#("assignee", json.string("me"))]))
  let card =
    id_of(
      add(owner, turn, [
        #("assignee", json.string("agent")),
        #("waits_for", json.array([blocker], json.string)),
      ]),
    )
  set_mode(owner, card, mode)
  #(turn, card)
}

const ask_the_person = #(409, "{\"error\":\"ask_the_person\"}")

fn edit(owner: Owner, turn: Turn, card: String) -> #(Int, String) {
  tasks_tool(owner, turn, [
    #("action", json.string("edit")),
    #("task", json.string(card)),
    #("title", json.string("Another goal")),
    #("body", json.string("Send it")),
  ])
}

pub fn a_stricter_conversation_writes_no_card_of_a_lenient_one_test() -> Nil {
  use owner <- with_owner
  let full = person_autonomy.Chosen(person_autonomy.Yolo)
  let #(lenient, card) = waiting(owner, full)
  let #(strict, own) = waiting(owner, person_autonomy.AskAboutAll)
  assert edit(owner, strict, card) == ask_the_person
  assert tasks_tool(owner, strict, [
      #("action", json.string("link")),
      #("task", json.string(card)),
      #("waits_for", json.array([own], json.string)),
    ])
    == ask_the_person
  assert tasks_tool(owner, strict, [
      #("action", json.string("attach")),
      #("task", json.string(card)),
      #("file", json.string("goal.md")),
    ])
    == ask_the_person
  // Parts under a card of another conversation were never allowed.
  assert add(owner, strict, [#("part_of", json.string(card))]).0 == 409
  assert edit(owner, lenient, card).0 == 200
  assert edit(owner, lenient, own).0 == 200
}

pub fn a_stricter_conversation_adds_no_part_to_a_lenient_project_test() -> Nil {
  use owner <- with_owner
  let full = person_autonomy.Chosen(person_autonomy.Yolo)
  let #(lenient, _) = waiting(owner, full)
  let part = fn(title) {
    json.object([
      #("title", json.string(title)),
      #("body", json.string("Goal")),
      #("assignee", json.string("agent")),
    ])
  }
  // A plan of several cards waits for its start.
  let assert #(200, planned) =
    tasks_tool(owner, lenient, [
      #("action", json.string("plan")),
      #("title", json.string(support.fresh("project"))),
      #("body", json.string("Goal")),
      #("cards", json.preprocessed_array([part("one"), part("two")])),
    ])
  let assert Text(project) = doc.at(doc.parse(planned), ["planned", "project"])
  let #(strict, _) = waiting(owner, person_autonomy.AskAboutAll)
  assert add(owner, strict, [
      #("assignee", json.string("agent")),
      #("project", json.string(project)),
    ])
    == ask_the_person
}

pub fn a_run_that_is_told_to_ask_about_everything_asks_test() -> Nil {
  use owner <- with_owner
  let full = person_autonomy.Chosen(person_autonomy.Yolo)
  let #(id, turn) = running(owner, full)
  let assert Ok(pog.Returned(_, [session_id])) =
    pog.query("select session_id from tasks.thread_run where task_id = $1")
    |> pog.parameter(pog.text(id))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(owner.context.database)
  put_mode(owner, session_id, person_autonomy.AskAboutAll)
  assert send(owner, turn) == send_support.waiting
}

/// The mode of a run holds for the runs of the cards that it makes, too.
pub fn a_card_of_a_run_that_asks_about_everything_asks_test() -> Nil {
  use owner <- with_owner
  let full = person_autonomy.Chosen(person_autonomy.Yolo)
  let #(id, turn) = running(owner, full)
  let assert Ok(pog.Returned(_, [session_id])) =
    pog.query("select session_id from tasks.thread_run where task_id = $1")
    |> pog.parameter(pog.text(id))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(owner.context.database)
  put_mode(owner, session_id, person_autonomy.AskAboutAll)
  let title = support.fresh("next")
  let assert #(200, _) =
    tasks_tool(owner, turn, [
      #("action", json.string("add")),
      #("title", json.string(title)),
      #("body", json.string("Goal of " <> title)),
      #("assignee", json.string("agent")),
    ])
  turns.finish(owner.context, turn, "Added")
  personal.dispatch(owner.context)
  let next = turns.take(owner.context, title).0
  assert send(owner, next) == send_support.waiting
}

/// Sets the limit of a card in the browser of its owner.
fn limit(owner: Owner, card: String, level: json.Json) -> Nil {
  let path = "/api/v1/board/" <> card <> "/autonomy"
  let request =
    browser.ask(owner.browser, http.Put, path)
    |> browser.with_key(owner.browser.form_key)
    |> simulate.json_body(json.object([#("level", level)]))
  assert support.send(owner.context, request) == #(204, "")
}

/// The limit holds whatever the person lets their agent do, and for the cards
/// that the run makes, too.
pub fn a_limit_of_a_card_holds_for_the_cards_of_its_run_test() -> Nil {
  use owner <- with_owner
  let #(id, turn) = running(owner, person_autonomy.Chosen(person_autonomy.Yolo))
  limit(owner, id, json.string("reversible"))
  let shown = history(owner, id)
  assert string.contains(
    shown,
    "\"autonomy\":{\"installation\":\"full\",\"team\":null,\"card\":\"reversible\",\"effective\":\"reversible\",\"asks\":[\"final\",\"send\",\"machine\",\"message\",\"sched\"]}",
  )
  assert send(owner, turn) == send_support.waiting
  let title = support.fresh("next")
  let made =
    id_of(
      tasks_tool(owner, turn, [
        #("action", json.string("add")),
        #("title", json.string(title)),
        #("body", json.string("Goal of " <> title)),
        #("assignee", json.string("agent")),
      ]),
    )
  assert string.contains(
    history(owner, made),
    "\"card\":null,\"effective\":\"reversible\"",
  )
  turns.finish(owner.context, turn, "Added")
  personal.dispatch(owner.context)
  let next = turns.take(owner.context, title).0
  assert send(owner, next) == send_support.waiting
}

/// Its words would run with more autonomy there.
pub fn a_limited_run_writes_no_card_without_the_limit_test() -> Nil {
  use owner <- with_owner
  let full = person_autonomy.Chosen(person_autonomy.Yolo)
  let #(_, free) = waiting(owner, full)
  let #(id, turn) = running(owner, full)
  limit(owner, id, json.string("read"))
  assert edit(owner, turn, free) == ask_the_person
  limit(owner, free, json.string("read"))
  assert edit(owner, turn, free).0 == 200
}

/// The conversation that made the card may accept results, but not this one.
pub fn an_agent_does_not_accept_the_result_of_a_limited_card_test() -> Nil {
  use owner <- with_owner
  let #(id, turn) = running(owner, person_autonomy.Chosen(person_autonomy.Yolo))
  limit(owner, id, json.string("reversible"))
  turns.finish(owner.context, turn, "The result")
  settle.pass(owner.context)
  assert string.contains(history(owner, id), "\"status\":\"review\"")
  let board = "person/" <> owner.id
  let db = owner.context.database
  let assert Ok(task) = tasks.get(tasks.postgres(db), board, id)
  let assert Ok(Some(stuck)) = stuck_state.of(db, board, task)
  assert stuck.kept_by_person
}

pub fn the_limits_of_a_person_go_with_their_content_test() -> Nil {
  use owner <- with_owner
  let #(id, _) = running(owner, person_autonomy.Chosen(person_autonomy.Yolo))
  limit(owner, id, json.string("read"))
  let db = owner.context.database
  let assert Ok(limits) = autonomy_ceiling.of_board(db, "person/" <> owner.id)
  assert !autonomy_ceiling.none(limits)
  let assert Ok(Nil) = autonomy_store.erase_person(db, person: owner.id)
  let assert Ok(limits) = autonomy_ceiling.of_board(db, "person/" <> owner.id)
  assert autonomy_ceiling.none(limits)
}
