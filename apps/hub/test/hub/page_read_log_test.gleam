//// What the conversation page reads again and again leaves one entry an hour,
//// not one for every request.

import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/action_log_support as log
import hub/api_session_support as browser
import hub/support
import people
import session_machines as machines
import wisp/simulate

pub fn reading_the_machine_of_a_conversation_is_recorded_once_an_hour_test() -> Nil {
  use database <- support.with_database
  let local = support.hub(database, None)
  let #(context, ada, owner) = browser.company(local, "Ada")
  let name = support.fresh("private")
  let question =
    browser.message(ada, name, "Hello") |> browser.with_key(ada.form_key)
  assert support.send(context, question).0 == 202
  let assert Ok(session) = context.conversations.find(owner, name)
  let path = "/api/v1/sessions/" <> name <> "/machine"
  let opened = fn(since) {
    log.after(database, since)
    |> log.targeting("session/" <> session)
    |> log.named("conversation.access")
    |> list.length
  }

  let assert Ok(#(machine, _)) = machines.register(database, owner, "")
  let start = log.mark(database)
  let read = fn() { support.send(context, browser.ask(ada, Get, path)) }
  assert read() == #(200, "{\"id\":\"\"}")
  assert read() == #(200, "{\"id\":\"\"}")
  // The message has already let the person in, within the hour.
  assert opened(start) == 0

  // A change leaves its entry each time.
  let change =
    browser.ask(ada, Put, path)
    |> browser.with_key(ada.form_key)
    |> simulate.json_body(json.object([#("id", json.string(machine))]))
  assert support.send(context, change).0 == 204
  assert opened(start) == 1
}

pub fn the_events_of_a_turn_are_recorded_once_an_hour_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("events")
  let text = support.fresh("message")
  assert support.message(context, name, text).0 == 202
  let #(_, claimed) = support.claim_until(context, text, 10)
  let turn = support.text_of(claimed, "turn_id")
  let start = log.mark(database)

  let assert Ok(Some(_)) =
    support.may_open_stream(context, people.local_user, turn)
  let assert Ok(Some(_)) =
    support.may_open_stream(context, people.local_user, turn)

  let entries =
    log.after(database, start)
    |> log.targeting("turn/" <> turn)
    |> log.named("turn.read")
  assert list.length(entries) == 1
}
