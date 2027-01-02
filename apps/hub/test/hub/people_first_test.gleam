//// The order of the queue through the routes of the board, of the chat and of
//// the engine, for a signed-in owner.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/company_people
import hub/context.{type Context, Context}
import hub/support
import hub/team_board/due
import sessions

fn with_owner(run: fn(Context, browser.Browser) -> Nil) -> Nil {
  use database <- support.with_database
  let hub = support.with_sandboxes(support.hub(database, None))
  let #(signed_in, user, _) = browser.company(hub, "Owner")
  let assert Some(provider) = signed_in.company
  let context = company_people.hub_of(signed_in, provider)
  support.drain(context)
  let turns = sessions.postgres_turns_limited(database, 2)
  run(Context(..context, turns:), user)
  support.drain(context)
}

fn card(context: Context, owner: browser.Browser, title: String) -> Nil {
  let fields = [
    #("title", json.string(title)),
    #("model", json.string(support.model)),
    #("assignee", json.string("agent")),
  ]
  let request =
    support.post("/api/v1/board", "", support.fresh("key"), fields)
    |> browser.with_cookie(owner.cookie)
    |> browser.with_key(owner.form_key)
  let assert #(200, _) = support.send(context, request)
  Nil
}

fn ask(context: Context, owner: browser.Browser, text: String) -> Nil {
  let request =
    browser.message(owner, support.fresh("chat"), text)
    |> browser.with_key(owner.form_key)
  let assert #(202, _) = support.send(context, request)
  Nil
}

/// What an engine gets, by the start of the question.
fn claim(
  context: Context,
  fields: List(#(String, json.Json)),
  known: List(String),
) -> String {
  let request =
    support.post(
      "/internal/v1/turns/claim",
      support.engine_token,
      support.fresh("claim"),
      fields,
    )
  case support.send(context, request) {
    #(200, body) -> {
      let question = support.text_of(body, "question")
      let assert Ok(found) = list.find(known, string.contains(question, _))
      found
    }
    #(status, body) -> string.inspect(#(status, body))
  }
}

pub fn a_question_passes_the_cards_and_only_so_many_cards_run_test() -> Nil {
  use context, owner <- with_owner
  let cards = list.map(["one", "two", "three"], support.fresh)
  list.each(cards, card(context, owner, _))
  due.pass(context)
  let question = support.fresh("question")
  ask(context, owner, question)
  let known = [question, ..cards]
  let any = []
  let people = [#("people_only", json.bool(True))]
  let nothing = string.inspect(#(204, ""))

  assert claim(context, people, known) == question
  assert claim(context, people, known) == nothing
  let first = claim(context, any, known)
  let second = claim(context, any, known)
  assert list.contains(cards, first) && list.contains(cards, second)
  assert first != second
  // Two automated turns of one person work, and the third card waits.
  assert claim(context, any, known) == nothing
  let another = support.fresh("another")
  ask(context, owner, another)
  assert claim(context, any, [another]) == another
  assert claim(context, [#("people_only", json.int(1))], known)
    == string.inspect(#(422, "{\"error\":\"invalid_body\"}"))
}
