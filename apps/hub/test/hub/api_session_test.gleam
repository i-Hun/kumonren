//// The public API for a browser: the session cookie, the form key, and which of
//// the two and the token decides.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/http.{Delete, Get, Head, Post}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support
import hub/api_session_support.{type Browser}
import hub/context.{type Context}
import hub/openapi
import hub/openapi_broken as broken
import hub/public_api
import hub/support
import people
import sessions
import wisp.{type Request}
import wisp/simulate

const unauthorized = #(401, "{\"error\":\"unauthorized\"}")

const no_form_key = #(403, "{\"error\":\"invalid_form_key\"}")

fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  run(support.hub(database, None))
}

fn send(context: Context, request: Request) -> #(Int, String) {
  let answer = api_session_support.answer(context, request)
  // Whatever the API says is not for a cache.
  assert response.get_header(answer, "cache-control") == Ok("no-store")
  assert response.get_header(answer, "location") == Error(Nil)
  #(answer.status, simulate.read_body(answer))
}

fn me(context: Context, browser: Browser) -> #(Int, String) {
  send(context, api_session_support.ask(browser, Get, "/api/v1/me"))
}

fn read(context: Context, browser: Browser, name: String) -> #(Int, String) {
  send(
    context,
    api_session_support.ask(browser, Get, "/api/v1/sessions/" <> name),
  )
}

pub fn the_api_says_how_to_sign_in_test() -> Nil {
  use context <- with_hub
  let ways = simulate.request(Get, "/api/v1/sign-in")
  assert send(context, ways) == #(200, "{\"kind\":\"token\"}")
  let #(company, _, _) = api_session_support.company(context, "Ada")
  assert send(company, ways)
    == #(
      200,
      "{\"kind\":\"company\",\"path\":\"/login/company?to=app\",\"terminal_path\":\"/login/terminal\"}",
    )
}

pub fn the_token_gives_a_cookie_and_a_form_key_test() -> Nil {
  use context <- with_hub
  let signed_in =
    api_session_support.answer(
      context,
      api_session_support.sign_in_request(support.access_token),
    )
  assert signed_in.status == 200
  let assert Ok(header) = response.get_header(signed_in, "set-cookie")
  let lower = string.lowercase(header)
  assert string.starts_with(lower, "kumonren=")
  assert string.contains(lower, "; httponly")
  assert string.contains(lower, "; samesite=lax")
  assert string.contains(lower, "; secure")
  assert !string.contains(header, support.access_token)
  assert !string.contains(simulate.read_body(signed_in), support.access_token)
  let first = api_session_support.sign_in(context)
  let second = api_session_support.sign_in(context)
  assert first.cookie != second.cookie
  assert first.form_key != second.form_key
  let person = "{\"person\":{\"id\":\"local\",\"name\":\"Local user\"},"
  let #(status, shown) = me(context, first)
  assert status == 200
  assert string.starts_with(
    shown,
    person <> "\"form_key\":\"" <> first.form_key <> "\",",
  )
  let by_token =
    simulate.request(Get, "/api/v1/me")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  let #(status, shown) = send(context, by_token)
  assert status == 200
  assert string.starts_with(shown, person <> "\"form_key\":null,")
}

pub fn a_wrong_token_signs_nobody_in_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let start = action_log_support.mark(database)
  let refused =
    api_session_support.answer(
      context,
      api_session_support.sign_in_request("wrong"),
    )
  assert refused.status == 401
  assert response.get_header(refused, "set-cookie") == Error(Nil)
  assert action_log_support.who(action_log_support.targeting(
      action_log_support.after(database, start),
      "sign_in/local",
    ))
    == [#("sign_in", audit.Anonymous, None, audit.Denied)]
}

/// What a form of another site can send without asking the hub first.
pub fn another_site_cannot_sign_a_browser_in_test() -> Nil {
  use context <- with_hub
  use kind <- list.each([
    "text/plain", "application/x-www-form-urlencoded", "multipart/form-data",
  ])
  let request =
    api_session_support.sign_in_request(support.access_token)
    |> simulate.header("content-type", kind)
    |> simulate.header("origin", "https://other.example")
  let refused = api_session_support.answer(context, request)
  assert refused.status == 415
  assert response.get_header(refused, "access-control-allow-origin")
    == Error(Nil)
  assert response.get_header(refused, "set-cookie") == Error(Nil)
}

pub fn nobody_of_a_company_signs_in_with_the_token_test() -> Nil {
  use context <- with_hub
  let #(context, _, _) = api_session_support.company(context, "Ada")
  let refused =
    api_session_support.answer(
      context,
      api_session_support.sign_in_request(support.access_token),
    )
  assert refused.status == 409
  assert response.get_header(refused, "set-cookie") == Error(Nil)
}

pub fn a_browser_reads_and_mutates_with_its_session_test() -> Nil {
  use context <- with_hub
  let browser = api_session_support.sign_in(context)
  let name = support.fresh("s")
  let request = api_session_support.message(browser, name, "from a browser")
  let sent =
    send(context, api_session_support.with_key(request, browser.form_key))
  assert sent.0 == 202
  let shown = read(context, browser, name)
  assert shown.0 == 200
  assert string.contains(shown.1, "from a browser")
  // The local user of the token and of the browser is the same person.
  assert support.read(context, name) == shown
}

pub fn a_person_of_a_company_acts_as_themselves_test() -> Nil {
  use context <- with_hub
  let #(context, ada, id) = api_session_support.company(context, "Ada")
  let shown = me(context, ada)
  assert shown.0 == 200
  assert string.contains(shown.1, "\"id\":\"" <> id <> "\",\"name\":\"Ada\"")
  let name = support.fresh("s")
  let assert #(202, _) = support.message(context, name, "of the local user")
  assert read(context, ada, name) == #(404, "{\"error\":\"unknown_session\"}")
  let assert Ok(Nil) =
    people.disable(context.people, person_id: id, by: audit.Installation)
  assert me(context, ada) == unauthorized
}

/// Every operation that is not a reading one, also one that comes later.
/// Sign-in has no session yet.
pub fn without_its_form_key_nothing_is_changed_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let browser = api_session_support.sign_in(context)
  let other = api_session_support.sign_in(context)
  let start = action_log_support.mark(database)
  let changing =
    openapi.documented_operations(openapi.document())
    |> list.filter(fn(of) {
      of.method != Get && of.path != "/api/v1/browser-session"
    })
  assert list.length(changing)
    == list.count(public_api.routes(), fn(route) { route.method != Get }) - 2
  let #(machine_only, by_browser) =
    list.partition(changing, fn(of) {
      of.path == "/api/v1/machine/claim"
      || of.path == "/api/v1/machine/complete"
    })
  list.each(machine_only, fn(of) {
    let request = api_session_support.ask(browser, of.method, of.path)
    assert openapi.call(context, of, request) == unauthorized
    let signed = api_session_support.with_key(request, browser.form_key)
    assert openapi.call(context, of, signed) == unauthorized
  })
  list.each(by_browser, fn(of) {
    let path =
      list.fold(openapi.placeholders(of.path), of.path, fn(path, name) {
        string.replace(path, "{" <> name <> "}", "1")
      })
    let request = api_session_support.ask(browser, of.method, path)
    assert openapi.call(context, of, request) == no_form_key
    use key <- list.each(["", "wrong", other.form_key])
    assert openapi.call(context, of, api_session_support.with_key(request, key))
      == no_form_key
  })
  let refusals =
    action_log_support.who(action_log_support.targeting(
      action_log_support.after(database, start),
      "api",
    ))
  assert list.length(refusals) == 4 * list.length(by_browser)
  assert list.unique(refusals)
    == [#("form.refused", audit.Anonymous, None, audit.Denied)]
}

pub fn a_refused_form_key_has_no_effect_test() -> Nil {
  use context <- with_hub
  let browser = api_session_support.sign_in(context)
  let other = api_session_support.sign_in(context)
  let name = support.fresh("s")
  let request = api_session_support.message(browser, name, "Hello")
  let refused = fn(request) {
    assert send(context, request) == no_form_key
    assert send(context, api_session_support.with_key(request, "wrong"))
      == no_form_key
    assert send(context, api_session_support.with_key(request, other.form_key))
      == no_form_key
  }
  refused(request)
  assert read(context, browser, name).0 == 404
  let turn = support.claimed(context, name)
  let stop = "/api/v1/sessions/" <> name <> "/turns/" <> turn.id <> "/stop"
  refused(api_session_support.ask(browser, Post, stop))
  assert support.states(context, name) == [sessions.Running]
  let stop =
    api_session_support.ask(browser, Post, stop)
    |> api_session_support.with_key(browser.form_key)
  assert send(context, stop).0 == 200
  assert support.states(context, name) == [sessions.Stopping]
}

pub fn a_method_without_an_operation_needs_the_form_key_too_test() -> Nil {
  use context <- with_hub
  let browser = api_session_support.sign_in(context)
  assert send(
      context,
      api_session_support.ask(browser, Delete, "/api/v1/board"),
    )
    == no_form_key
  let request =
    api_session_support.ask(browser, Delete, "/api/v1/board")
    |> api_session_support.with_key(browser.form_key)
  assert send(context, request).0 == 405
  assert send(context, api_session_support.ask(browser, Head, "/api/v1/board")).0
    == 405
}

pub fn a_cookie_that_we_never_gave_is_nobody_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let made_up =
    crypto.strong_random_bytes(32) |> bit_array.base64_url_encode(False)
  let encoded = bit_array.base64_encode(<<made_up:utf8>>, False)
  let real = api_session_support.sign_in(context)
  let start = action_log_support.mark(database)
  let tampered = [
    "",
    "kumonren=",
    "kumonren=%%",
    "kumonren=" <> encoded,
    real.cookie <> "x",
    string.replace(real.cookie, "kumonren=", "kumonren=A"),
    // The name of a company's cookie means nothing here.
    "__Host-" <> real.cookie,
  ]
  list.each(tampered, fn(cookie) {
    let browser = api_session_support.Browser(cookie, real.form_key)
    assert me(context, browser) == unauthorized
    let request =
      api_session_support.message(browser, support.fresh("s"), "Hello")
    assert send(context, api_session_support.with_key(request, real.form_key))
      == unauthorized
  })
  let refusals =
    action_log_support.who(action_log_support.targeting(
      action_log_support.after(database, start),
      "api",
    ))
  assert list.length(refusals) == 2 * list.length(tampered)
  assert list.unique(refusals)
    == [#("token.refused", audit.Anonymous, None, audit.Denied)]
}

fn sign_out(browser: Browser) -> Request {
  api_session_support.ask(browser, Delete, "/api/v1/browser-session")
}

pub fn a_signed_out_session_opens_nothing_test() -> Nil {
  use context <- with_hub
  let gone = api_session_support.sign_in(context)
  let other = api_session_support.sign_in(context)
  // Neither without the key nor with the key of another session.
  assert send(context, sign_out(gone)) == no_form_key
  assert send(
      context,
      api_session_support.with_key(sign_out(gone), other.form_key),
    )
    == no_form_key
  assert me(context, gone).0 == 200
  let request = api_session_support.with_key(sign_out(gone), gone.form_key)
  let out = api_session_support.answer(context, request)
  assert out.status == 204
  let assert Ok(cleared) = response.get_header(out, "set-cookie")
  assert string.starts_with(cleared, "kumonren=;")
  assert string.contains(cleared, "Max-Age=0")
  // The browser forgets the cookie, a thief does not.
  assert me(context, gone) == unauthorized
  let message = api_session_support.message(gone, support.fresh("s"), "Hello")
  assert send(context, api_session_support.with_key(message, gone.form_key))
    == unauthorized
  assert me(context, other).0 == 200
  // The answer was lost and the browser asks again.
  assert send(context, request).0 == 204
}

pub fn a_token_decides_alone_test() -> Nil {
  use context <- with_hub
  let browser = api_session_support.sign_in(context)
  let name = support.fresh("s")
  let request =
    api_session_support.message(browser, name, "Hello")
    |> api_session_support.with_key(browser.form_key)
  let with = fn(request, token) {
    simulate.header(request, "authorization", token)
  }
  use token <- list.each(["", "Bearer wrong", "Bearer ", "Basic YTpi"])
  assert send(context, with(request, token)) == unauthorized
  assert send(context, with(sign_out(browser), token)) == unauthorized
  assert me(context, browser).0 == 200
  // The right one needs no form key, whatever the cookie is.
  let right = "Bearer " <> support.access_token
  assert send(
      context,
      with(api_session_support.message(browser, name, "Hello"), right),
    ).0
    == 202
  assert send(context, with(sign_out(browser), right))
    == #(409, "{\"error\":\"no_browser_session\"}")
}

pub fn a_silent_database_is_no_end_of_a_session_test() -> Nil {
  use context <- with_hub
  let browser = api_session_support.sign_in(context)
  use away <- broken.database_away(context)
  assert me(away, browser) == #(503, "{\"error\":\"try_again\"}")
}

pub fn every_refusal_is_kept_out_of_caches_test() -> Nil {
  use context <- with_hub
  let browser = api_session_support.sign_in(context)
  assert send(context, api_session_support.ask(browser, Get, "/api/v1/nothing")).0
    == 404
  let plain =
    api_session_support.message(browser, support.fresh("s"), "Hello")
    |> api_session_support.with_key(browser.form_key)
    |> simulate.string_body("Hello")
  assert send(context, plain).0 == 415
  let invalid =
    api_session_support.sign_in_request("x")
    |> simulate.json_body(json.object([]))
  assert send(context, invalid).0 == 422
}
