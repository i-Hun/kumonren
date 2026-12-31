//// A browser that uses the public API with the cookie of its session.

import gleam/bit_array
import gleam/crypto
import gleam/http.{type Method, Delete, Get, Post}
import gleam/http/request.{type Request as HttpRequest, Request}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/action_log_support as log
import hub/company_people
import hub/context.{type Context, Context}
import hub/router
import hub/support
import people
import wisp.{type Request, type Response}
import wisp/simulate

/// `cookie` is the header as the browser sends it.
pub type Browser {
  Browser(cookie: String, form_key: String)
}

pub fn sign_in_request(token: String) -> Request {
  simulate.request(Post, "/api/v1/browser-session")
  |> simulate.json_body(json.object([#("token", json.string(token))]))
}

/// The local user signs in through the API.
pub fn sign_in(context: Context) -> Browser {
  let response = router.handle(sign_in_request(support.access_token), context)
  let body = simulate.read_body(response)
  assert response.status == 200 as body
  Browser(log.cookie(response), support.text_of(body, "form_key"))
}

/// Return the old cookie so tests can check that it was not logged.
pub fn sign_in_and_out(context: Context) -> String {
  let browser = sign_in(context)
  let request =
    ask(browser, Delete, "/api/v1/browser-session")
    |> with_key(browser.form_key)
  assert router.handle(request, context).status == 204
  browser.cookie
}

pub fn with_cookie(request: Request, cookie: String) -> Request {
  let headers =
    list.filter(request.headers, fn(header) { header.0 != "authorization" })
  simulate.header(Request(..request, headers:), "cookie", cookie)
}

/// A request without a body and without the form key.
pub fn ask(browser: Browser, method: Method, path: String) -> Request {
  simulate.request(method, path) |> with_cookie(browser.cookie)
}

pub fn with_key(request: Request, form_key: String) -> Request {
  simulate.header(request, "x-form-key", form_key)
}

/// The request of somebody with a good session and no form key.
pub fn without_form_key(context: Context, request: Request) -> Request {
  with_cookie(request, sign_in(context).cookie)
}

/// A message with the cookie and without the form key.
pub fn message(browser: Browser, name: String, text: String) -> Request {
  support.post("/api/v1/sessions/" <> name <> "/messages", "", "r-1", [
    #("text", json.string(text)),
  ])
  |> with_cookie(browser.cookie)
}

pub fn answer(
  context: Context,
  request: HttpRequest(wisp.Connection),
) -> Response {
  router.handle(request, context)
}

pub fn fresh_subject() -> String {
  crypto.strong_random_bytes(8) |> bit_array.base16_encode
}

/// It knows one person.
pub fn provider(subject: String, name: String) -> people.Provider {
  let word = people.Confirmed(subject:, name:, refresh_token: Some("r"))
  company_people.provider(300, fn(_) { Ok(word) }, fn(_) { Ok(word) })
}

/// The whole way of a browser through the provider of the company.
pub fn through_provider(
  context: Context,
  subject: String,
  name: String,
) -> Response {
  through(context, provider(subject, name))
}

/// The same through this provider.
pub fn through(context: Context, provider: people.Provider) -> Response {
  let context = Context(..context, company: Some(provider))
  let begun = router.handle(simulate.request(Get, "/login/company"), context)
  let assert Ok(address) = response.get_header(begun, "location")
  let assert Ok(#("", state)) =
    string.split_once(address, company_people.sign_in_page)
  let callback = "/" <> string.join(context.callback_path, "/")
  simulate.request(Get, callback <> "?code=good&state=" <> state)
  |> simulate.header("cookie", log.cookie(begun))
  |> router.handle(context)
}

/// The header with the session that this answer gave, if it gave one.
pub fn session_of(response: Response) -> Option(String) {
  let headers = list.key_filter(response.headers, "set-cookie")
  case list.find(headers, string.starts_with(_, "__Host-kumonren=")) {
    Error(Nil) -> None
    Ok(header) -> {
      let assert Ok(#(cookie, _)) = string.split_once(header, ";")
      Some(cookie)
    }
  }
}

/// The app gets a refusal code, never a session or provider details.
pub fn sign_in_failed(response: Response, code: String) -> Nil {
  assert response.status == 303
  assert response.get_header(response, "location")
    == Ok("/app/?signin=" <> code)
  assert session_of(response) == None
}

/// A hub of a company, and somebody of it who has just signed in.
pub fn company(context: Context, name: String) -> #(Context, Browser, String) {
  let provider = provider(fresh_subject(), name)
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let assert Ok(people.SignedIn(person:, cookie:)) =
    people.sign_in_company(
      context.people,
      provider,
      door: people.Everybody(first_administrator: None),
      attempt:,
      state:,
      code: "code",
      open: fn(_, start) { start(context.people, False) },
    )
  let header =
    "__Host-kumonren=" <> bit_array.base64_encode(<<cookie:utf8>>, False)
  #(
    Context(..context, company: Some(provider)),
    Browser(header, people.form_key(cookie)),
    person.id,
  )
}
