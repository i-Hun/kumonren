//// Reads the action log, and signs a browser in and out, for its tests.

import audit
import gleam/http
import gleam/http/response
import gleam/list
import gleam/option.{type Option}
import gleam/string
import hub/context.{type Context}
import hub/router
import hub/support
import pog
import wisp
import wisp/simulate

/// Every entry after this id.
pub fn after(db: pog.Connection, id: Int) -> List(audit.RecordedAction) {
  let assert Ok(page) = audit.actions(db, after: id, limit: 500)
  case list.last(page) {
    Ok(last) -> list.append(page, after(db, last.id))
    Error(Nil) -> []
  }
}

/// The id of the newest entry: what a test writes comes after it.
pub fn mark(db: pog.Connection) -> Int {
  case list.last(after(db, 0)) {
    Ok(last) -> last.id
    Error(Nil) -> 0
  }
}

pub type Who =
  #(String, audit.Actor, Option(String), audit.Outcome)

pub fn who(entries: List(audit.RecordedAction)) -> List(Who) {
  list.map(entries, fn(entry) {
    let audit.Action(actor:, on_behalf_of:, name:, outcome:, ..) = entry.action
    #(name, actor, on_behalf_of, outcome)
  })
}

pub fn targeting(
  entries: List(audit.RecordedAction),
  target: String,
) -> List(audit.RecordedAction) {
  list.filter(entries, fn(entry) { entry.action.target == target })
}

pub fn named(
  entries: List(audit.RecordedAction),
  name: String,
) -> List(audit.RecordedAction) {
  list.filter(entries, fn(entry) { entry.action.name == name })
}

pub fn cookie(page: wisp.Response) -> String {
  let assert Ok(header) = response.get_header(page, "set-cookie")
  let assert Ok(#(value, _)) = string.split_once(header, ";")
  value
}

pub fn hidden(html: String, name: String) -> String {
  let assert Ok(#(_, rest)) =
    string.split_once(html, "name=\"" <> name <> "\" type=\"hidden\" value=\"")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  value
}

/// The local user types a token on the first page.
pub fn local_login(context: Context, token: String) -> wisp.Response {
  let page = router.handle(simulate.request(http.Get, "/"), context)
  let csrf = hidden(simulate.read_body(page), "csrf")
  simulate.request(http.Post, "/login")
  |> simulate.header("cookie", cookie(page))
  |> simulate.form_body([#("csrf", csrf), #("token", token)])
  |> router.handle(context)
}

/// The local user signs in and out again; the answer is the session cookie.
pub fn sign_in_and_out(context: Context) -> String {
  let session = cookie(local_login(context, support.access_token))
  let page =
    simulate.request(http.Get, "/")
    |> simulate.header("cookie", session)
    |> router.handle(context)
  let csrf = hidden(simulate.read_body(page), "csrf")
  let response =
    simulate.request(http.Post, "/logout")
    |> simulate.header("cookie", session)
    |> simulate.form_body([#("csrf", csrf)])
    |> router.handle(context)
  assert response.status == 303
  session
}
