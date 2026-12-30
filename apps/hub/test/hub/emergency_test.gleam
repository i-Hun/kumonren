//// The emergency account of a company: off by default, a way in while the
//// provider is away, and over as soon as an administrator is back.

import audit
import gleam/http.{Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/action_log_support as log
import hub/api_caller
import hub/api_session_support.{type Browser, Browser}
import hub/company_people
import hub/context.{type Context, Context}
import hub/cookies
import hub/emergency
import hub/operator
import hub/router
import hub/support
import people
import person_sessions
import rights
import wisp.{type Response}
import wisp/simulate

const cookie_name = "__Host-kumonren-emergency="

/// The provider of this company does not answer.
fn with_company(run: fn(Context, Browser, String) -> Nil) -> Nil {
  use database <- support.with_database
  let #(context, admin, id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let silent = fn(_) { Error(people.TryAgain("away")) }
  let provider = company_people.provider(300, silent, silent)
  let context = Context(..context, company: Some(provider))
  use <- company_people.appointed(database, id)
  run(context, admin, id)
}

/// Also where the sign-in never worked, so that nobody but the local user is
/// known.
pub fn off_ends_it_before_anybody_has_signed_in_test() -> Nil {
  use context, _, _ <- with_company
  switch(context, True)
  switch(context, False)
  assert emergency.is_on(context) == Ok(False)
}

/// There it would take the only person's roles away, those in teams too.
pub fn off_is_refused_without_a_company_sign_in_test() -> Nil {
  use database <- support.with_database
  let assert Error(_) = emergency.switch(database, on: False, company: False)
  Nil
}

fn switch(context: Context, on: Bool) -> Nil {
  let company = context.company != None
  let assert Ok(_) = emergency.switch(context.database, on:, company:)
  Nil
}

fn sign_in(context: Context, token: String) -> Response {
  api_session_support.sign_in_request(token) |> router.handle(context)
}

/// The browser of the emergency account.
fn entered(context: Context) -> Browser {
  let answer = sign_in(context, support.access_token)
  let body = simulate.read_body(answer)
  assert answer.status == 200 as body
  let assert Ok(cookie) =
    list.key_filter(answer.headers, "set-cookie")
    |> list.find(string.starts_with(_, cookie_name))
  let assert Ok(#(cookie, _)) = string.split_once(cookie, ";")
  Browser(cookie, support.text_of(body, "form_key"))
}

fn me(context: Context, browser: Browser) -> #(Int, String) {
  let answer =
    api_session_support.ask(browser, Get, "/api/v1/me")
    |> router.handle(context)
  #(answer.status, simulate.read_body(answer))
}

pub fn the_token_opens_a_company_only_while_the_account_is_on_test() -> Nil {
  use context, _, id <- with_company
  let refused = sign_in(context, support.access_token)
  assert refused.status == 409
  assert list.key_filter(refused.headers, "set-cookie") == []

  let start = log.mark(context.database)
  switch(context, True)
  assert sign_in(context, "wrong").status == 401
  let browser = entered(context)
  let #(status, body) = me(context, browser)
  assert status == 200
  assert string.contains(body, "\"id\":\"local\"")
  assert string.contains(body, "\"administrator\":true")
  // It manages the company, for one lets a person in.
  let zoe = company_people.waiting(context.database, "Zoe").id
  let admit =
    api_session_support.ask(browser, Put, "/api/v1/people/" <> zoe <> "/access")
    |> api_session_support.with_key(browser.form_key)
    |> simulate.json_body(json.object([#("admitted", json.bool(True))]))
  assert router.handle(admit, context).status == 200
  let entries = log.after(context.database, start)
  assert log.who(log.targeting(entries, "company"))
    == [#("role.changed", audit.Installation, None, audit.Done)]
  let local = audit.Person(people.local_user.id)
  assert log.who(log.targeting(entries, "person/local"))
    == [#("sign_in", local, None, audit.Allowed)]

  // The other administrator keeps the role, and a second `on` changes nothing.
  switch(context, True)
  let store = rights.postgres(context.database)
  assert rights.require_administrator(store, person: id) == Ok(Nil)

  switch(context, False)
  assert me(context, browser).0 == 401
  assert sign_in(context, support.access_token).status == 409
  // Not even the bearer token administers the company any more.
  assert rights.require_administrator(store, person: people.local_user.id)
    == Error(rights.Denied)
}

pub fn an_open_answer_ends_with_the_account_test() -> Nil {
  use context, _, _ <- with_company
  switch(context, True)
  let browser = entered(context)
  let assert Ok(caller) =
    api_session_support.ask(browser, Get, "/api/v1/me")
    |> api_caller.admit(context, "api")
  assert api_caller.still_admitted(context, caller) == Ok(True)
  switch(context, False)
  assert api_caller.still_admitted(context, caller) == Ok(False)
}

/// An installation that had no company sign-in made the local user its
/// administrator. That role is not `emergency on`.
pub fn a_role_from_before_the_company_sign_in_opens_nothing_test() -> Nil {
  use context, _, id <- with_company
  switch(context, False)
  left_over(context, id)
  let store = rights.postgres(context.database)
  let local = people.local_user.id
  assert emergency.is_on(context) == Ok(False)
  assert sign_in(context, support.access_token).status == 409
  // The hub of a company takes it away when it starts, from the token too.
  let assert Ok(Nil) = emergency.withdraw_left_over(context.database)
  assert rights.require_administrator(store, person: local)
    == Error(rights.Denied)

  // Asked for, it opens the account, and a start of the hub leaves it.
  switch(context, True)
  let browser = entered(context)
  let assert Ok(Nil) = emergency.withdraw_left_over(context.database)
  assert me(context, browser).0 == 200
  switch(context, False)

  // Over a left over role the command gives its own.
  left_over(context, id)
  switch(context, True)
  assert emergency.is_on(context) == Ok(True)
  switch(context, False)
}

pub fn a_later_grant_brings_back_no_session_test() -> Nil {
  use context, _, _ <- with_company
  switch(context, True)
  let browser = entered(context)
  let assert Ok(Some(first)) = emergency.grant(context.database)
  // The role goes and no session is deleted, as when the store fails there.
  let store = rights.postgres(context.database)
  let assert Ok(Nil) =
    rights.remove_person(
      store,
      member: people.local_user.id,
      by: "installation",
    )
  assert me(context, browser).0 == 401
  switch(context, False)
  switch(context, True)
  assert me(context, browser).0 == 401
  // One that was still being made when the first grant ended.
  let assert Ok(late) = people.sign_in_local(context.people)
  let assert Ok(Nil) =
    person_sessions.bind(context.database, cookie: late.cookie, grant: first)
  let late = Browser(cookie_name <> cookies.value(late.cookie), "")
  assert me(context, late).0 == 401
  // And one under no grant opens nothing either.
  let assert Ok(unbound) = people.sign_in_local(context.people)
  let unbound = Browser(cookie_name <> cookies.value(unbound.cookie), "")
  assert me(context, unbound).0 == 401
  assert me(context, entered(context)).0 == 200
  switch(context, False)
}

/// No start of the hub has taken the left over role away yet.
pub fn the_token_has_no_company_rights_without_a_grant_test() -> Nil {
  use context, _, id <- with_company
  switch(context, False)
  left_over(context, id)
  let asked = fn() {
    let answer =
      simulate.request(Get, "/api/v1/people")
      |> simulate.header("authorization", "Bearer " <> support.access_token)
      |> router.handle(context)
    answer.status
  }
  assert asked() == 403
  switch(context, True)
  assert asked() == 200
  switch(context, False)
  assert asked() == 403
}

/// The local user as administrator by the word of somebody else than the
/// command.
fn left_over(context: Context, administrator: String) -> Nil {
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

/// The two cookies are judged by two rules, so neither secret works in the place
/// of the other.
pub fn a_session_works_only_under_its_own_name_test() -> Nil {
  use context, admin, _ <- with_company
  switch(context, True)
  let emergency = entered(context)
  let assert Ok(#(_, secret)) = string.split_once(emergency.cookie, "=")
  let as_person = Browser("__Host-kumonren=" <> secret, "")
  assert me(context, as_person).0 == 401
  let assert Ok(#(_, secret)) = string.split_once(admin.cookie, "=")
  let as_emergency = Browser(cookie_name <> secret, "")
  assert me(context, as_emergency).0 == 401
  switch(context, False)
}

pub fn the_browser_signs_out_of_the_account_test() -> Nil {
  use context, _, _ <- with_company
  switch(context, True)
  let browser = entered(context)
  let out =
    api_session_support.ask(browser, Delete, "/api/v1/browser-session")
    |> api_session_support.with_key(browser.form_key)
    |> router.handle(context)
  assert out.status == 204
  assert list.any(list.key_filter(out.headers, "set-cookie"), fn(header) {
    string.starts_with(header, cookie_name <> ";")
  })
  assert me(context, browser).0 == 401
  // Without the form key nothing changes.
  let browser = entered(context)
  let refused =
    api_session_support.ask(browser, Post, "/api/v1/teams")
    |> simulate.json_body(json.object([#("team", json.string("x"))]))
    |> router.handle(context)
  assert refused.status == 403
  switch(context, False)
}

pub fn it_ends_when_an_administrator_signs_in_with_the_company_test() -> Nil {
  use context, _, _ <- with_company
  switch(context, True)
  let browser = entered(context)
  let subject = api_session_support.fresh_subject()
  // Somebody without the role ends nothing.
  let _ = api_session_support.through_provider(context, subject, "Bob")
  assert me(context, browser).0 == 200
  let assert Ok(everybody) = people.everybody(context.people)
  let assert Ok(bob) =
    list.find(everybody, fn(one) { one.person.subject == subject })
  let store = rights.postgres(context.database)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: bob.person.id,
      role: Some(rights.Lead),
      seen: 0,
      person: people.local_user.id,
    )
  let _ = api_session_support.through_provider(context, subject, "Bob")
  assert me(context, browser).0 == 401
  assert emergency.is_on(context) == Ok(False)
  let assert Ok(Nil) =
    rights.remove_person(store, member: bob.person.id, by: "installation")
  Nil
}

pub fn the_commands_are_read_test() -> Nil {
  assert operator.parse(["emergency", "on"]) == Ok(operator.Emergency(True))
  assert operator.parse(["emergency", "off"]) == Ok(operator.Emergency(False))
  assert operator.parse(["emergency"])
    == Error(operator.UnknownCommand(["emergency"]))
}
