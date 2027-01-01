//// Browser and role changes for testing questions on a shared team card.

import approvals
import gleam/http.{Get}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/api_session_support as browser
import hub/context.{type Context}
import hub/support
import pog
import rights

pub fn withdraw(
  db: pog.Connection,
  admin: String,
  team: String,
  member: String,
) -> Nil {
  let store = rights.postgres(db)
  let scope = "team/" <> team
  let assert Ok(roles) = rights.list_roles(store, scope:, person: admin)
  let assert Ok(rights.RoleChange(number: seen, role: Some(rights.Member), ..)) =
    list.find(roles, fn(change) { change.member == member })
  assert rights.change_role(
      store,
      scope:,
      member:,
      role: None,
      seen:,
      person: admin,
    )
    == Ok(rights.Done)
}

pub fn inbox(context: Context, user: browser.Browser) -> String {
  let assert #(200, body) =
    support.send(context, browser.ask(user, Get, "/api/v1/approvals"))
  body
}

pub fn answer(
  context: Context,
  user: browser.Browser,
  question: approvals.Question,
) -> Int {
  let path = "/api/v1/approvals/" <> question.request_id
  let request =
    support.post(path, "", support.fresh("answer"), [
      #("decision", json.string("approve")),
      #("action_digest", json.string(question.action_digest)),
    ])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
  support.send(context, request).0
}
