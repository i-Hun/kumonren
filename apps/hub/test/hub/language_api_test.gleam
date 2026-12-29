//// A person chooses the language of the interface once for all their browsers.

import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None, Some}
import hub/api_session_support as session
import hub/context.{type Context}
import hub/openapi
import hub/support
import people
import wisp/simulate

fn read(context: Context, browser: session.Browser) -> openapi.Value {
  let request = session.ask(browser, Get, "/api/v1/me")
  let answer = session.answer(context, request)
  assert answer.status == 200
  openapi.at(openapi.parse(simulate.read_body(answer)), ["language"])
}

fn put(
  context: Context,
  browser: session.Browser,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  let request =
    session.ask(browser, Put, "/api/v1/me/language")
    |> session.with_key(browser.form_key)
    |> simulate.json_body(json.object(fields))
  let answer = session.answer(context, request)
  #(answer.status, simulate.read_body(answer))
}

pub fn the_language_is_shared_by_browsers_but_not_by_people_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(context, ada, id) = session.company(context, "Ada")
  let #(_, grace, grace_id) = session.company(context, "Grace")
  assert read(context, ada) == openapi.Null
  assert put(context, ada, [
      #("person_id", json.string(grace_id)),
      #("language", json.string("ru")),
    ])
    == #(204, "")
  assert read(context, grace) == openapi.Null
  assert read(context, ada) == openapi.Text("ru")
  let assert Ok(person) = people.find_person(context.people, person_id: id)
  let signed_in = session.through_provider(context, person.subject, "Ada")
  let assert Some(cookie) = session.session_of(signed_in)
  let other = session.Browser(cookie, "")
  assert read(context, other) == openapi.Text("ru")
  assert put(context, ada, [#("language", json.string("en"))]) == #(204, "")
  assert read(context, other) == openapi.Text("en")
}

pub fn invalid_choices_do_not_replace_the_saved_language_test() -> Nil {
  use database <- support.with_database
  let #(context, browser, _) =
    session.company(support.hub(database, None), "Ada")
  assert put(context, browser, [#("language", json.string("ru"))]) == #(204, "")
  assert put(context, browser, [#("language", json.string("de"))])
    == #(422, "{\"error\":\"invalid_body\"}")
  assert read(context, browser) == openapi.Text("ru")
}
