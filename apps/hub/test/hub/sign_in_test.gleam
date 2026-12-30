//// Sign-in of a person of a company through the routes, with a stand-in for the
//// provider. `test/scenarios/sign_in` does the same with a real one.

import audit
import exception
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Delete, Get}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri
import hub/api_session_support.{type Browser, Browser}
import hub/context.{type Context, Context}
import hub/router
import hub/setup/service
import hub/support
import identity
import people
import pog
import rights
import wisp.{type Response}
import wisp/simulate

const page = "https://login.example/authorize?state="

/// A hub of a company. Codes that reach the provider are written down.
fn company(database: pog.Connection, codes: Subject(String)) -> Context {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word =
    people.Confirmed(subject:, name: "<b>Ada</b>", refresh_token: Some("r"))
  let provider =
    people.custom_provider(
      issuer: "https://login.example",
      fresh_seconds: 300,
      grant_secret: "a secret of the tests",
      grant_url: fn(_, _) { Ok("https://login.example") },
      sign_in_url: fn(attempt) {
        Ok(page <> uri.percent_encode(people.attempt_state(attempt)))
      },
      exchange: fn(code, _) {
        process.send(codes, code)
        case code {
          "good" -> Ok(word)
          "silent" -> Error(people.TryAgain("no answer"))
          _ -> Error(people.ProviderRefused("invalid_grant"))
        }
      },
      refresh: fn(_, _) { Ok(word) },
    )
  let context = support.hub(database, None)
  Context(..context, company: Some(provider))
}

fn get(context: Context, path: String, cookies: String) -> Response {
  simulate.request(Get, path)
  |> simulate.header("cookie", cookies)
  |> router.handle(context)
}

/// The whole header that sets a cookie of this name.
fn set_cookie(response: Response, name: String) -> Option(String) {
  list.key_filter(response.headers, "set-cookie")
  |> list.find(string.starts_with(_, name <> "="))
  |> option.from_result
}

fn cookie(response: Response, name: String) -> String {
  let assert Some(header) = set_cookie(response, name)
  let lower = string.lowercase(header)
  assert string.contains(lower, "; secure")
  assert string.contains(lower, "; httponly")
  assert string.contains(lower, "; samesite=lax")
  assert string.contains(lower, "; path=/;")
  assert !string.contains(lower, "domain=")
  let assert Ok(#(value, _)) = string.split_once(header, ";")
  value
}

/// The cookie of an attempt that has begun and its state.
fn begin(context: Context) -> #(String, String) {
  let response = get(context, "/login/company", "")
  assert response.status == 303
  let assert Ok(address) = response.get_header(response, "location")
  let assert Ok(#("", state)) = string.split_once(address, page)
  #(cookie(response, "__Host-kumonren_attempt"), state)
}

/// The address where the provider sends the browser back.
fn callback(context: Context) -> String {
  "/" <> string.join(context.callback_path, "/")
}

fn return(
  context: Context,
  attempt: String,
  state: String,
  code: String,
) -> Response {
  let query = uri.query_to_string([#("state", state), #("code", code)])
  get(context, callback(context) <> "?" <> query, attempt)
}

fn sign_in(context: Context) -> String {
  let #(attempt, state) = begin(context)
  let response = return(context, attempt, state, "good")
  assert response.status == 303
  assert response.get_header(response, "location") == Ok("/app/")
  assert response.get_header(response, "cache-control") == Ok("no-store")
  assert response.get_header(response, "referrer-policy") == Ok("no-referrer")
  cookie(response, "__Host-kumonren")
}

fn browser(context: Context) -> Browser {
  let session = sign_in(context)
  let me = get(context, "/api/v1/me", session)
  assert me.status == 200
  assert response.get_header(me, "cache-control") == Ok("no-store")
  let body = simulate.read_body(me)
  let assert Ok(name) =
    json.parse(body, decode.at(["person", "name"], decode.string))
  assert name == "<b>Ada</b>"
  Browser(session, support.text_of(body, "form_key"))
}

/// The browser gets no session of its own, and the code that it shows
/// is a session for a program, with a form key like any other.
pub fn a_program_in_a_terminal_signs_in_with_a_code_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let away = get(context, "/login/terminal", "")
  assert away.status == 303
  let assert Ok(address) = response.get_header(away, "location")
  let assert Ok(#("", state)) = string.split_once(address, page)
  let attempt = cookie(away, "__Host-kumonren_attempt")

  let shown = return(context, attempt, state, "good")
  assert shown.status == 200
  assert response.get_header(shown, "cache-control") == Ok("no-store")
  assert set_cookie(shown, "__Host-kumonren") == None
  let assert [_, _, code, ..] = string.split(simulate.read_body(shown), "\n")

  let session = "__Host-kumonren=" <> code
  let me = get(context, "/api/v1/me", session)
  assert me.status == 200
  let form_key = support.text_of(simulate.read_body(me), "form_key")
  let ended =
    simulate.request(Delete, "/api/v1/browser-session")
    |> simulate.header("cookie", session)
    |> simulate.header("x-form-key", form_key)
    |> router.handle(context)
  assert ended.status == 204
  assert get(context, "/api/v1/me", session).status == 401
}

pub fn team_verification_requires_a_fresh_terminal_proof_of_the_admin_session_test() -> Nil {
  use database <- support.with_database
  let base = company(database, process.new_subject())
  let setting = fn(name) {
    case name {
      "KUMONREN_TEAM_SETUP" -> Some("chat")
      _ -> base.installation.setting(name)
    }
  }
  let context =
    Context(
      ..base,
      installation: service.Dependencies(..base.installation, setting:),
    )
  let admin = browser(context)
  let me = get(context, "/api/v1/me", admin.cookie) |> simulate.read_body
  let assert Ok(id) = json.parse(me, decode.at(["person", "id"], decode.string))
  let roles = rights.postgres(database)
  let assert Ok(_) = rights.first_administrator(roles, person: id)
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      rights.remove_person(roles, member: id, by: "installation")
  })

  let check = fn(session, verification) {
    simulate.request(Get, "/api/v1/setup/status")
    |> simulate.header("cookie", session)
    |> simulate.header("x-kumonren-setup-verification", verification)
    |> router.handle(context)
  }
  let challenge = "abcdef0123456789abcdef0123456789"
  assert check(admin.cookie, challenge <> ".invalid").status == 403
  let away =
    get(context, "/login/terminal?setup_verify=" <> challenge, admin.cookie)
  let assert Ok(address) = response.get_header(away, "location")
  let assert Ok(#("", state)) = string.split_once(address, page)
  let attempt = cookie(away, "__Host-kumonren_attempt")
  let denied = return(context, attempt, state, "wrong")
  assert denied.status == 303

  let away =
    get(context, "/login/terminal?setup_verify=" <> challenge, admin.cookie)
  let assert Ok(address) = response.get_header(away, "location")
  let assert Ok(#("", state)) = string.split_once(address, page)
  let attempt = cookie(away, "__Host-kumonren_attempt")
  let shown = return(context, attempt, state, "good")
  assert shown.status == 200
  assert set_cookie(shown, "__Host-kumonren") == None
  let assert [_, _, code, ..] = string.split(simulate.read_body(shown), "\n")
  let assert Ok(#(session, proof)) = string.split_once(code, ".")
  let terminal = "__Host-kumonren=" <> session
  assert check(admin.cookie, challenge <> "." <> proof).status == 403
  let old_challenge = "00000000000000000000000000000000"
  assert check(terminal, old_challenge <> "." <> proof).status == 403
  let verified = check(terminal, challenge <> "." <> proof)
  assert verified.status == 200
  assert json.parse(
      simulate.read_body(verified),
      decode.at(["not_checked"], decode.list(decode.string)),
    )
    == Ok([])
  let recorded = get(context, "/api/v1/setup/status", terminal)
  assert json.parse(
      simulate.read_body(recorded),
      decode.at(["not_checked"], decode.list(decode.string)),
    )
    == Ok(["sign_in"])
}

/// The code is shown once: a second return gives none.
pub fn a_code_for_a_terminal_comes_once_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let away = get(context, "/login/terminal", "")
  let assert Ok(address) = response.get_header(away, "location")
  let assert Ok(#("", state)) = string.split_once(address, page)
  let attempt = cookie(away, "__Host-kumonren_attempt")
  assert return(context, attempt, state, "good").status == 200
  let again = return(context, attempt, state, "good")
  assert again.status == 303
  assert response.get_header(again, "location")
    == Ok("/app/?signin=start_again")
}

pub fn a_person_signs_in_and_out_test() -> Nil {
  use database <- support.with_database
  let standard = company(database, process.new_subject())
  assert standard.callback_path == ["auth", "callback"]
  use callback_path <- list.each([
    standard.callback_path,
    ["oauth2", "callback"],
    // Next to a team bookmark, and still not one of them.
    ["teams", "oauth2", "callback"],
  ])
  let context =
    Context(..company(database, process.new_subject()), callback_path:)
  let first = get(context, "/api/v1/sign-in", "")
  assert first.status == 200
  let body = simulate.read_body(first)
  assert support.text_of(body, "kind") == "company"
  assert support.text_of(body, "path") == "/login/company?to=app"
  assert support.text_of(body, "terminal_path") == "/login/terminal"
  let signed_in = browser(context)
  let out =
    api_session_support.ask(signed_in, Delete, "/api/v1/browser-session")
  assert router.handle(out, context).status == 403
  let sign_out = fn(key) {
    api_session_support.with_key(out, key) |> router.handle(context)
  }
  assert sign_out("wrong").status == 403
  assert sign_out(browser(context).form_key).status == 403
  assert get(context, "/api/v1/me", signed_in.cookie).status == 200
  let out = sign_out(signed_in.form_key)
  assert out.status == 204
  let assert Some(cleared) = set_cookie(out, "__Host-kumonren")
  assert string.contains(cleared, "Max-Age=0")
  // The old cookie opens nothing, also when a browser or a thief kept it.
  assert get(context, "/api/v1/me", signed_in.cookie).status == 401
  assert ask(context, signed_in, support.fresh("revoked")).status == 401
}

pub fn only_the_callback_path_of_the_settings_is_served_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let other = Context(..context, callback_path: ["oauth2", "callback"])
  let #(attempt, state) = begin(other)
  let query = uri.query_to_string([#("state", state), #("code", "good")])
  assert get(other, "/auth/callback?" <> query, attempt).status == 404
  assert get(context, "/oauth2/callback?" <> query, attempt).status == 404
  // Neither of them has spent the attempt.
  let back = return(other, attempt, state, "good")
  assert response.get_header(back, "location") == Ok("/app/")
  let _ = cookie(back, "__Host-kumonren")
  Nil
}

fn failed(response: Response, code: String) -> Nil {
  api_session_support.sign_in_failed(response, code)
  let assert Some(spent) = set_cookie(response, "__Host-kumonren_attempt")
  assert string.contains(spent, "Max-Age=0")
}

pub fn a_return_without_its_own_attempt_is_refused_test() -> Nil {
  let codes = process.new_subject()
  use database <- support.with_database
  let context = company(database, codes)
  let #(mine, state) = begin(context)
  let #(_, foreign) = begin(context)
  let refused = failed(_, "start_again")
  refused(return(context, "", state, "good"))
  refused(return(context, mine, foreign, "good"))
  refused(return(context, mine, "", "good"))
  refused(return(context, mine <> "x", state, "good"))
  refused(get(context, callback(context) <> "?code=good", mine))
  refused(get(context, callback(context), mine))
  assert process.receive(codes, 0) == Error(Nil)
}

/// A browser may keep a cookie longer than we asked, so the end is inside it.
pub fn a_return_that_comes_too_late_is_refused_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let attempt = people.new_attempt()
  let return_with_end = fn(end) {
    let name = "__Host-kumonren_attempt"
    let value = end <> ":app:" <> people.attempt_to_text(attempt)
    let kept =
      wisp.ok()
      |> wisp.set_cookie(
        simulate.request(Get, "/"),
        name,
        value,
        wisp.Signed,
        60,
      )
      |> cookie(name)
    return(context, kept, people.attempt_state(attempt), "good")
  }
  failed(return_with_end("1700000000"), "start_again")
  let valid = return_with_end("99999999999")
  assert response.get_header(valid, "location") == Ok("/app/")
  assert option.is_some(set_cookie(valid, "__Host-kumonren"))
}

pub fn a_return_works_once_test() -> Nil {
  let codes = process.new_subject()
  use database <- support.with_database
  let context = company(database, codes)
  let #(attempt, state) = begin(context)
  let first = return(context, attempt, state, "good")
  assert first.status == 303
  let assert Some(spent) = set_cookie(first, "__Host-kumonren_attempt")
  assert string.contains(spent, "Max-Age=0")
  // The browser forgets the cookie, a thief does not.
  failed(return(context, attempt, state, "good"), "start_again")
  assert process.receive(codes, 0) == Ok("good")
  assert process.receive(codes, 0) == Error(Nil)
}

pub fn a_refusal_of_the_provider_gives_no_session_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let error = fn(error) {
    let #(attempt, state) = begin(context)
    let query = uri.query_to_string([#("state", state), #("error", error)])
    get(context, callback(context) <> "?" <> query, attempt)
  }
  failed(error("access_denied"), "refused")
  failed(error("temporarily_unavailable"), "no_answer")
}

pub fn the_web_interface_gets_only_a_sign_in_failure_code_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  failed(
    get(context, callback(context) <> "?signin=refused", ""),
    "start_again",
  )
  let outcome = fn(code) {
    let #(attempt, state) = begin(context)
    return(context, attempt, state, code)
  }
  failed(outcome("private detail"), "refused")
  failed(outcome("silent"), "no_answer")
  let waiting = Context(..context, door: people.ApprovedOnly(None))
  let #(attempt, state) = begin(waiting)
  failed(return(waiting, attempt, state, "good"), "waiting")
  let me = get(context, "/api/v1/me", sign_in(context))
  let assert Ok(id) =
    json.parse(
      simulate.read_body(me),
      decode.at(["person", "id"], decode.string),
    )
  let assert Ok(Nil) =
    people.disable(context.people, person_id: id, by: audit.Installation)
  failed(outcome("good"), "disabled")
}

/// Nothing in the request chooses where a fresh session goes.
pub fn no_address_from_outside_is_followed_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let #(attempt, state) = begin(context)
  let query =
    uri.query_to_string([
      #("state", state),
      #("code", "good"),
      #("next", "https://evil.example"),
      #("redirect_uri", "https://evil.example"),
    ])
  let response = get(context, callback(context) <> "?" <> query, attempt)
  assert response.get_header(response, "location") == Ok("/app/")
}

pub fn a_sign_in_always_returns_to_the_app_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let returned_to = fn(query) {
    let begun = get(context, "/login/company" <> query, "")
    let assert Ok(address) = response.get_header(begun, "location")
    let assert Ok(#("", state)) = string.split_once(address, page)
    let attempt = cookie(begun, "__Host-kumonren_attempt")
    let response = return(context, attempt, state, "good")
    response.get_header(response, "location")
  }
  assert returned_to("?to=app") == Ok("/app/")
  assert returned_to("") == Ok("/app/")
  assert returned_to("?to=https://evil.example") == Ok("/app/")
  assert returned_to("?to=//evil.example") == Ok("/app/")
}

/// The names of the local user are free for a person of the company: they lead
/// to conversations of their own.
pub fn a_person_of_a_company_sees_only_their_own_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let id = support.fresh("private")
  let assert #(202, _) = support.message(context, id, "secret question")
  let signed_in = browser(context)
  let path = "/api/v1/sessions/"
  let foreign = get(context, path <> id, signed_in.cookie)
  let absent = get(context, path <> support.fresh("absent"), signed_in.cookie)
  assert foreign.status == 404
  assert simulate.read_body(foreign) == simulate.read_body(absent)
  assert get(context, path <> id, "").status == 401
  assert ask(context, signed_in, id).status == 202
  let own = simulate.read_body(get(context, path <> id, signed_in.cookie))
  assert string.contains(own, "let me in")
  assert !string.contains(own, "secret question")
}

fn ask(context: Context, browser: Browser, id: String) -> Response {
  api_session_support.message(browser, id, "let me in")
  |> api_session_support.with_key(browser.form_key)
  |> router.handle(context)
}

pub fn two_people_of_a_company_ask_next_to_a_sandbox_test() -> Nil {
  use database <- support.with_database
  support.drain(company(database, process.new_subject()))
  let claim_of_a_new_person = fn() {
    // Each stand-in of a company confirms a person of its own.
    let context =
      support.with_sandboxes(company(database, process.new_subject()))
    assert ask(context, browser(context), support.fresh("mine")).status == 202
    let #(_, body) = support.claim_until(context, "let me in", 1)
    let field = fn(name) {
      let assert Ok(value) =
        json.parse(body, decode.at(["sandbox", name], decode.string))
      value
    }
    #(field("name"), field("key"))
  }
  let #(first, first_key) = claim_of_a_new_person()
  let #(second, second_key) = claim_of_a_new_person()
  assert first != "local" && second != "local" && first != second
  assert first_key == identity.sandbox_key(secret: "test", name: first)
  assert second_key == identity.sandbox_key(secret: "test", name: second)
  assert first_key != second_key
}

pub fn each_kind_of_installation_has_its_own_way_in_test() -> Nil {
  use database <- support.with_database
  let company = company(database, process.new_subject())
  let local = Context(..company, company: None)
  assert get(local, "/login/company", "").status == 404
  assert get(local, callback(local) <> "?state=a&code=good", "").status == 404
  let post =
    api_session_support.sign_in_request(support.access_token)
    |> router.handle(company)
  assert post.status == 409
  assert response.get_header(post, "set-cookie") == Error(Nil)
  // A cookie without the prefix may come from a neighbour host.
  let assert Ok(#(_, value)) = string.split_once(sign_in(company), "=")
  let planted = get(company, "/api/v1/me", "kumonren=" <> value)
  assert planted.status == 401
}

pub fn a_cookie_that_we_never_gave_is_nobody_test() -> Nil {
  use database <- support.with_database
  let context = company(database, process.new_subject())
  let made_up =
    crypto.strong_random_bytes(32) |> bit_array.base64_url_encode(False)
  let as_cookie =
    "__Host-kumonren=" <> bit_array.base64_encode(<<made_up:utf8>>, False)
  let real = browser(context)
  use cookie <- list.each([
    as_cookie,
    "__Host-kumonren=",
    "__Host-kumonren=%%",
    real.cookie <> "x",
  ])
  let me = get(context, "/api/v1/me", cookie)
  assert me.status == 401
  assert set_cookie(me, "__Host-kumonren") == None
  assert ask(context, Browser(..real, cookie:), support.fresh("tampered")).status
    == 401
}
