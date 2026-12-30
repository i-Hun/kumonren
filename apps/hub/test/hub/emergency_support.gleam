//// The hub of a company whose provider does not answer, for the tests of its
//// emergency account.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/api_session_support.{type Browser, Browser}
import hub/company_people
import hub/context.{type Context, Context}
import hub/emergency
import hub/router
import hub/support
import people
import pog
import rights
import wisp.{type Response}
import wisp/simulate

pub const cookie_name = "__Host-kumonren-emergency="

/// The provider of this company does not answer.
pub fn with_company(run: fn(Context, Browser, String) -> Nil) -> Nil {
  use database <- support.with_database
  // The database is shared, and these tests count the rows of the local user.
  let assert Ok(_) =
    pog.query("delete from people.browser_session where person_id = 'local'")
    |> pog.execute(database)
  let #(context, admin, id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let silent = fn(_) { Error(people.TryAgain("away")) }
  let provider = company_people.provider(300, silent, silent)
  let context = Context(..context, company: Some(provider))
  use <- company_people.appointed(database, id)
  run(context, admin, id)
}

pub fn switch(context: Context, on: Bool) -> Nil {
  let company = context.company != None
  let assert Ok(_) = emergency.switch(context.database, on:, company:)
  Nil
}

pub fn sign_in(context: Context, token: String) -> Response {
  api_session_support.sign_in_request(token) |> router.handle(context)
}

/// The browser of the emergency account.
pub fn entered(context: Context) -> Browser {
  let answer = sign_in(context, support.access_token)
  let body = simulate.read_body(answer)
  assert answer.status == 200 as body
  let assert Ok(cookie) =
    list.key_filter(answer.headers, "set-cookie")
    |> list.find(string.starts_with(_, cookie_name))
  let assert Ok(#(cookie, _)) = string.split_once(cookie, ";")
  Browser(cookie, support.text_of(body, "form_key"))
}

/// The end of a sign-in with the company by this person, who exists already.
pub fn signs_in_with_company(
  context: Context,
  person_id: String,
) -> Result(people.SignedIn, people.Refusal) {
  let assert Ok(person) = people.find_person(context.people, person_id:)
  use _, _ <- emergency.company_sign_in(context.database, context.people)
  Ok(people.SignedIn(person:, cookie: ""))
}

/// The local user as administrator by the word of somebody else than the
/// command.
pub fn left_over(context: Context, administrator: String) -> Nil {
  let store = rights.postgres(context.database)
  let local = people.local_user.id
  let assert Ok(changes) =
    rights.list_roles(store, scope: "company", person: administrator)
  let seen =
    list.filter(changes, fn(change) { change.member == local })
    |> list.last
    |> result.map(fn(change) { change.number })
    |> result.unwrap(0)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: local,
      role: Some(rights.Lead),
      seen:,
      person: administrator,
    )
  Nil
}
