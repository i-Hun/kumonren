//// The background grant in the browser: the second way to the provider right
//// after a sign-in, and the API where a person withdraws it.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Put}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import hub/api_session_support
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/router
import hub/support
import mattermost
import people
import wisp.{type Request, type Response}
import wisp/simulate

const session_cookie = "__Host-kumonren"

const attempt_cookie = "__Host-kumonren_attempt"

/// A hub of a company with a bot in Mattermost. Codes that reach the provider
/// are written down.
fn company(codes: Subject(String)) -> Context {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name: "Ada", refresh_token: Some("r"))
  let provider =
    company_people.provider(
      300,
      fn(code) {
        process.send(codes, code)
        case code {
          "good" -> Ok(word)
          "somebody" -> Ok(people.Confirmed(..word, subject: subject <> "2"))
          "bare" -> Ok(people.Confirmed(..word, refresh_token: None))
          "silent" -> Error(people.TryAgain("no answer"))
          _ -> Error(people.ProviderRefused("invalid_grant"))
        }
      },
      fn(_) { Ok(word) },
    )
  let db = support.database()
  let ctx = company_people.hub_of(support.hub(db, None), provider)
  let api = mattermost.http("https://chat.example", "token")
  Context(..ctx, mattermost: Some(Mattermost(mattermost.postgres(db), api)))
}

fn get(ctx: Context, path: String, cookies: List(String)) -> Response {
  simulate.request(Get, path)
  |> simulate.header("cookie", string.join(cookies, "; "))
  |> router.handle(ctx)
}

fn location(response: Response) -> String {
  assert response.status == 303
  let assert Ok(address) = response.get_header(response, "location")
  address
}

fn cookie(response: Response, name: String) -> String {
  let assert Ok(header) =
    list.key_filter(response.headers, "set-cookie")
    |> list.find(string.starts_with(_, name <> "="))
  let assert Ok(#(value, _)) = string.split_once(header, ";")
  value
}

/// The browser at the provider: its attempt and the state in the address.
fn sent(response: Response, page: String) -> #(String, String) {
  let assert Ok(#("", state)) = string.split_once(location(response), page)
  #(cookie(response, attempt_cookie), state)
}

fn callback(ctx: Context) -> String {
  "/" <> string.join(ctx.callback_path, "/") <> "?"
}

fn return(
  ctx: Context,
  cookies: List(String),
  state: String,
  code: String,
) -> Response {
  let query = uri.query_to_string([#("state", state), #("code", code)])
  get(ctx, callback(ctx) <> query, cookies)
}

/// The answer to a sign-in that the provider allowed.
fn signed_in(ctx: Context) -> Response {
  let #(attempt, state) =
    get(ctx, "/login/company", []) |> sent(company_people.sign_in_page)
  return(ctx, [attempt], state, "good")
}

fn person(ctx: Context, session: String) -> String {
  let assert Ok(#(_, value)) = string.split_once(session, "=")
  let assert Ok(bits) = bit_array.base64_decode(value)
  let assert Ok(secret) = bit_array.to_string(bits)
  let assert Ok(visit) =
    people.resume_session(
      ctx.people,
      ctx.company,
      cookie: secret,
      unattended: False,
    )
  visit.person.id
}

fn grant(ctx: Context, session: String) -> people.Grant {
  let background = people.background(ctx.people, ctx.company)
  let assert Ok(grant) = background.grant(person(ctx, session))
  grant
}

pub fn a_sign_in_brings_a_grant_without_a_question_test() -> Nil {
  let codes = process.new_subject()
  let ctx = company(codes)
  let first = signed_in(ctx)
  let session = cookie(first, session_cookie)
  let #(attempt, state) = sent(first, company_people.silent_page)
  assert grant(ctx, session) == people.Absent
  let second = return(ctx, [session, attempt], state, "good")
  assert location(second) == "/app/"
  assert list.any(second.headers, fn(header) {
    string.starts_with(header.1, attempt_cookie <> "=")
    && string.contains(header.1, "Max-Age=0")
  })
  assert grant(ctx, session) == people.Given
  // The same session goes on, and the next sign-in asks for nothing more.
  assert !list.any(second.headers, fn(header) {
    string.starts_with(header.1, session_cookie <> "=")
  })
  assert location(signed_in(ctx)) == "/app/"
}

/// A provider that needs the consent of the person refused the silent request.
/// The link of the page is their choice, so there it can ask them. The provider
/// sends them back to the address of the settings.
pub fn a_person_who_chose_it_may_be_asked_by_the_provider_test() -> Nil {
  let ctx =
    Context(..company(process.new_subject()), callback_path: [
      "oauth2", "callback",
    ])
  let first = signed_in(ctx)
  let session = cookie(first, session_cookie)
  let #(attempt, state) = sent(first, company_people.silent_page)
  let query =
    uri.query_to_string([#("state", state), #("error", "consent_required")])
  let _ = get(ctx, callback(ctx) <> query, [session, attempt])
  assert grant(ctx, session) == people.Absent
  let #(attempt, state) =
    get(ctx, "/login/background", [session]) |> sent(company_people.grant_page)
  assert location(return(ctx, [session, attempt], state, "good"))
    == "/app/background"
  assert grant(ctx, session) == people.Given
}

pub fn no_grant_is_asked_for_without_a_surface_that_needs_it_test() -> Nil {
  let ctx = Context(..company(process.new_subject()), mattermost: None)
  let response = signed_in(ctx)
  assert location(response) == "/app/"
  assert grant(ctx, cookie(response, session_cookie)) == people.Absent
}

pub fn a_sign_in_with_to_app_ends_at_home_after_the_grant_test() -> Nil {
  use #(code, granted) <- list.each([
    #("good", people.Given),
    #("denied", people.Absent),
  ])
  let ctx = company(process.new_subject())
  let #(attempt, state) =
    get(ctx, "/login/company?to=app", [])
    |> sent(company_people.sign_in_page)
  let first = return(ctx, [attempt], state, "good")
  let session = cookie(first, session_cookie)
  let #(attempt, state) = sent(first, company_people.silent_page)
  assert location(return(ctx, [session, attempt], state, code)) == "/app/"
  assert grant(ctx, session) == granted
}

/// Whatever the provider answers the second time, the person is signed in, and
/// nobody is sent there a third time.
pub fn a_failed_grant_leaves_the_person_signed_in_test() -> Nil {
  use code <- list.each(["denied", "silent", "bare", "somebody"])
  let ctx = company(process.new_subject())
  let first = signed_in(ctx)
  let session = cookie(first, session_cookie)
  let #(attempt, state) = sent(first, company_people.silent_page)
  assert location(return(ctx, [session, attempt], state, code)) == "/app/"
  assert grant(ctx, session) == people.Absent
  assert get(ctx, "/api/v1/me", [session]).status == 200
}

pub fn an_error_of_the_provider_leaves_the_person_signed_in_test() -> Nil {
  let codes = process.new_subject()
  let ctx = company(codes)
  let first = signed_in(ctx)
  let session = cookie(first, session_cookie)
  let #(attempt, state) = sent(first, company_people.silent_page)
  let query =
    uri.query_to_string([#("state", state), #("error", "login_required")])
  let second = get(ctx, callback(ctx) <> query, [session, attempt])
  assert location(second) == "/app/"
  assert grant(ctx, session) == people.Absent
  assert process.receive(codes, 0) == Ok("good")
  assert process.receive(codes, 0) == Error(Nil)
}

pub fn an_attempt_for_a_grant_is_no_sign_in_test() -> Nil {
  let ctx = company(process.new_subject())
  let #(attempt, state) = sent(signed_in(ctx), company_people.silent_page)
  let response = return(ctx, [attempt], state, "good")
  assert location(response) == "/app/"
  assert !list.any(response.headers, fn(header) {
    string.starts_with(header.1, session_cookie <> "=")
  })
}

pub fn an_attempt_to_sign_in_brings_no_grant_test() -> Nil {
  let ctx = Context(..company(process.new_subject()), mattermost: None)
  let session = cookie(signed_in(ctx), session_cookie)
  let #(attempt, state) =
    get(ctx, "/login/company", [session]) |> sent(company_people.sign_in_page)
  let again = return(ctx, [session, attempt], state, "good")
  // It is a sign-in: a new session, and still no grant.
  assert cookie(again, session_cookie) != session
  assert grant(ctx, session) == people.Absent
}

const background_path = "/api/v1/background"

fn change(session: String, allowed: Bool) -> Request {
  simulate.request(Put, background_path)
  |> api_session_support.with_cookie(session)
  |> simulate.json_body(json.object([#("allowed", json.bool(allowed))]))
}

fn shown(ctx: Context, session: String) -> String {
  let response = get(ctx, background_path, [session])
  assert response.status == 200
  support.text_of(simulate.read_body(response), "grant")
}

pub fn a_person_withdraws_the_grant_and_allows_it_again_test() -> Nil {
  let ctx = company(process.new_subject())
  let first = signed_in(ctx)
  let session = cookie(first, session_cookie)
  let #(attempt, state) = sent(first, company_people.silent_page)
  let _ = return(ctx, [session, attempt], state, "good")
  let me = get(ctx, "/api/v1/me", [session])
  let key = support.text_of(simulate.read_body(me), "form_key")
  let allow = fn(allowed) {
    change(session, allowed)
    |> api_session_support.with_key(key)
    |> router.handle(ctx)
  }
  assert shown(ctx, session) == "given"
  assert allow(False).status == 204
  assert grant(ctx, session) == people.Withdrawn
  // Neither a sign-in nor a link from elsewhere brings it back.
  assert location(signed_in(ctx)) == "/app/"
  assert location(get(ctx, "/login/background", [session])) == "/app/background"
  assert shown(ctx, session) == "withdrawn"
  assert allow(True).status == 204
  assert shown(ctx, session) == "absent"
  let #(attempt, state) =
    get(ctx, "/login/background", [session]) |> sent(company_people.grant_page)
  assert location(return(ctx, [session, attempt], state, "good"))
    == "/app/background"
  assert grant(ctx, session) == people.Given
}

pub fn only_the_form_of_the_person_changes_the_grant_test() -> Nil {
  let ctx = company(process.new_subject())
  let session = cookie(signed_in(ctx), session_cookie)
  let request = change(session, False)
  use request <- list.each([
    request,
    api_session_support.with_key(request, "wrong"),
  ])
  assert support.send(ctx, request)
    == #(403, "{\"error\":\"invalid_form_key\"}")
  assert grant(ctx, session) == people.Absent
}

pub fn the_grant_needs_a_session_and_a_company_test() -> Nil {
  let ctx = company(process.new_subject())
  assert get(ctx, background_path, []).status == 401
  assert location(get(ctx, "/login/background", [])) == "/app/"
  let local = Context(..ctx, company: None)
  let browser = api_session_support.sign_in(local)
  assert get(local, background_path, [browser.cookie]).status == 404
  assert get(local, "/login/background", []).status == 404
}

pub fn a_grant_asked_for_with_to_app_ends_at_background_test() -> Nil {
  let ctx = company(process.new_subject())
  let session = cookie(signed_in(ctx), session_cookie)
  let #(attempt, state) =
    get(ctx, "/login/background?to=app", [session])
    |> sent(company_people.grant_page)
  assert location(return(ctx, [session, attempt], state, "good"))
    == "/app/background"
  // With the grant there is nothing to ask for.
  assert location(get(ctx, "/login/background?to=app", [session]))
    == "/app/background"
}
