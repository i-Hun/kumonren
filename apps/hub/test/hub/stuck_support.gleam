//// What the tests of a person's board and their autonomy share.

import autonomy_store
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/api_session_support as browser
import hub/company_people
import hub/context.{type Context}
import hub/delegation_support as turns
import hub/openapi.{Text} as doc
import hub/support.{type Turn}
import hub/team_board/personal
import person_autonomy
import pog
import storage
import task_personal
import tasks

pub type Owner {
  Owner(context: Context, browser: browser.Browser, id: String)
}

/// An owner at the level Limited, where a test then lets the agent decide.
pub fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use owner <- with_newcomer
  level(owner, person_autonomy.Limited)
  run(owner)
}

pub fn level(owner: Owner, mode: person_autonomy.Mode) -> Nil {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(
      owner.context.database,
      autonomy_store.NotStored,
    )
    autonomy_store.choose_mode(tx, owner.id, mode)
  }
  Nil
}

/// An owner who has chosen no level.
pub fn with_newcomer(run: fn(Owner) -> Nil) -> Nil {
  use db <- support.with_database
  let hub = support.with_sandboxes(support.hub(db, None))
  let #(signed_in, user, id) = browser.company(hub, "Owner")
  let assert Some(provider) = signed_in.company
  let context = company_people.hub_of(signed_in, provider)
  support.drain(context)
  run(Owner(context, user, id))
  support.drain(context)
}

/// A conversation of the owner, with a turn that works.
pub fn chat(owner: Owner) -> #(String, Turn) {
  let name = support.fresh("chat")
  #(name, say(owner, name, name))
}

pub fn say(owner: Owner, conversation: String, text: String) -> Turn {
  // A conversation takes more than one message, each with a key of its own.
  let path = "/api/v1/sessions/" <> conversation <> "/messages"
  let request =
    support.post(path, "", support.fresh("r"), [#("text", json.string(text))])
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(202, _) = support.send(owner.context, request)
  turns.take(owner.context, text).0
}

pub fn tool(
  owner: Owner,
  turn: Turn,
  fields: List(#(String, String)),
) -> #(Int, String) {
  support.call(
    owner.context,
    turn,
    turn.token,
    "tasks",
    support.fresh("call"),
    list.map(fields, fn(field) { #(field.0, json.string(field.1)) }),
  )
}

pub const ask_the_person = #(409, "{\"error\":\"ask_the_person\"}")

pub fn card(owner: Owner, id: String) -> tasks.Task {
  let assert Ok(found) =
    tasks.get(owner.context.tasks, "person/" <> owner.id, id)
  found
}

pub fn history(owner: Owner, id: String) -> String {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/board/" <> id)
  let assert #(200, body) = support.send(owner.context, request)
  body
}

pub fn add(owner: Owner, turn: Turn, title: String) -> String {
  let assert #(200, added) =
    tool(owner, turn, [
      #("action", "add"),
      #("title", title),
      #("body", "Goal of " <> title),
      #("assignee", "agent"),
    ])
  let assert Text(id) = doc.at(doc.parse(added), ["task", "id"])
  id
}

/// Makes the cards in a new conversation and ends that turn.
pub fn made(owner: Owner, titles: List(String)) -> #(String, List(String)) {
  let #(conversation, turn) = chat(owner)
  let ids = list.map(titles, add(owner, turn, _))
  turns.finish(owner.context, turn, "Added")
  personal.dispatch(owner.context)
  #(conversation, ids)
}

/// Runs the turns of these cards, which all end with this answer.
pub fn run_cards(owner: Owner, titles: List(String), answer: String) -> Nil {
  let working =
    list.map(titles, fn(title) { turns.take(owner.context, title).0 })
  list.each(working, turns.finish(owner.context, _, answer))
}

pub fn allow(owner: Owner, aspect: person_autonomy.Aspect) -> Nil {
  set(owner, aspect, person_autonomy.AgentDecides)
}

pub fn ask_about(owner: Owner, aspect: person_autonomy.Aspect) -> Nil {
  set(owner, aspect, person_autonomy.AskMe)
}

fn set(
  owner: Owner,
  aspect: person_autonomy.Aspect,
  value: person_autonomy.Value,
) -> Nil {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(
      owner.context.database,
      autonomy_store.NotStored,
    )
    autonomy_store.set_aspect(
      tx,
      person: owner.id,
      level: person_autonomy.Unlimited,
      aspect:,
      value:,
    )
  }
  Nil
}

pub fn conversation_mode(
  owner: Owner,
  card: String,
  mode: person_autonomy.ConversationMode,
) -> Nil {
  let session_id = session_of(owner, card)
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

/// The id under which the hub keeps the conversation that created the card.
pub fn session_of(owner: Owner, card: String) -> String {
  let assert Ok(pog.Returned(_, [session])) =
    pog.query("select session_id from tasks.origin where task_id = $1")
    |> pog.parameter(pog.text(card))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(owner.context.database)
  session
}

/// The message that woke the conversation, and its turn.
pub fn woken(owner: Owner, marker: String) -> #(Turn, String) {
  let #(turn, claim) = turns.take(owner.context, marker)
  #(turn, support.text_of(claim, "question"))
}

pub fn waiting(owner: Owner) -> Int {
  let assert Ok(rows) = task_personal.pending(owner.context.database)
  list.count(rows, fn(row) { row.board_id == "person/" <> owner.id })
}
