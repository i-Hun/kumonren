//// Sign-in of a person of a company through the routes, with a stand-in for the
//// provider. `test/scenarios/sign_in` does the same with a real one.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Post}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri
import hub/context.{type Context, Context}
import hub/router
import hub/support
import hub/web_ui
import identity
import people
import wisp.{type Response}
import wisp/simulate

const page = "https://login.example/authorize?state="

/// A hub of a company. Codes that reach the provider are written down.
fn company(codes: Subject(String)) -> Context {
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
  let ctx = support.hub(support.database(), None)
  Context(..ctx, company: Some(provider))
}

fn get(ctx: Context, path: String, cookies: String) -> Response {
  simulate.request(Get, path)
  |> simulate.header("cookie", cookies)
  |> router.handle(ctx)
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
fn begin(ctx: Context) -> #(String, String) {
  let response = get(ctx, "/login/company", "")
  assert response.status == 303
  let assert Ok(address) = response.get_header(response, "location")
  let assert Ok(#("", state)) = string.split_once(address, page)
  #(cookie(response, "__Host-kumoren_attempt"), state)
}

/// The address where the provider sends the browser back.
fn callback(ctx: Context) -> String {
  "/" <> string.join(ctx.callback_path, "/")
}

fn return(
  ctx: Context,
  attempt: String,
  state: String,
  code: String,
) -> Response {
  let query = uri.query_to_string([#("state", state), #("code", code)])
  get(ctx, callback(ctx) <> "?" <> query, attempt)
}

fn sign_in(ctx: Context) -> String {
  let #(attempt, state) = begin(ctx)
  let response = return(ctx, attempt, state, "good")
  assert response.status == 303
  assert response.get_header(response, "location") == Ok("/")
  cookie(response, "__Host-kumoren")
}

fn hidden(html: String, name: String) -> String {
  let assert Ok(#(_, rest)) =
    string.split_once(html, "name=\"" <> name <> "\" type=\"hidden\" value=\"")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  value
}

pub fn a_person_signs_in_and_out_test() -> Nil {
  let standard = company(process.new_subject())
  assert standard.callback_path == ["auth", "callback"]
  use callback_path <- list.each([
    standard.callback_path,
    ["oauth2", "callback"],
    // Next to pages of the hub, and still not one of them.
    ["teams", "oauth2", "callback"],
  ])
  let ctx = Context(..company(process.new_subject()), callback_path:)
  let first = get(ctx, "/", "")
  assert first.status == 200
  let html = simulate.read_body(first)
  assert string.contains(html, "href=\"/login/company\"")
  // Nobody of a company signs in with the token of the local user.
  assert !string.contains(html, "<form")
  let session = sign_in(ctx)
  let page = get(ctx, "/", session)
  assert page.status == 200
  assert response.get_header(page, "cache-control") == Ok("no-store")
  let html = simulate.read_body(page)
  assert string.contains(html, "Signed in as &lt;b&gt;Ada&lt;/b&gt;")
  let sign_out = fn(fields) {
    simulate.request(Post, "/logout")
    |> simulate.header("cookie", session)
    |> simulate.form_body(fields)
    |> router.handle(ctx)
  }
  assert sign_out([]).status == 403
  assert sign_out([#("csrf", "wrong")]).status == 403
  // Another person's form does not fit either.
  let other = simulate.read_body(get(ctx, "/", sign_in(ctx)))
  assert sign_out([#("csrf", hidden(other, "csrf"))]).status == 403
  assert string.contains(
    simulate.read_body(get(ctx, "/", session)),
    "Signed in",
  )
  let out = sign_out([#("csrf", hidden(html, "csrf"))])
  assert out.status == 303
  let assert Some(cleared) = set_cookie(out, "__Host-kumoren")
  assert string.contains(cleared, "Max-Age=0")
  // The old cookie opens nothing, also when a browser or a thief kept it.
  let again = simulate.read_body(get(ctx, "/", session))
  assert !string.contains(again, "Signed in")
  assert string.contains(again, "href=\"/login/company\"")
}

pub fn only_the_callback_path_of_the_settings_is_served_test() -> Nil {
  let ctx = company(process.new_subject())
  let other = Context(..ctx, callback_path: ["oauth2", "callback"])
  let #(attempt, state) = begin(other)
  let query = uri.query_to_string([#("state", state), #("code", "good")])
  assert get(other, "/auth/callback?" <> query, attempt).status == 404
  assert get(ctx, "/oauth2/callback?" <> query, attempt).status == 404
  // Neither of them has spent the attempt.
  assert return(other, attempt, state, "good").status == 303
}

pub fn a_return_without_its_own_attempt_is_refused_test() -> Nil {
  let codes = process.new_subject()
  let ctx = company(codes)
  let #(mine, state) = begin(ctx)
  let #(_, foreign) = begin(ctx)
  let refused = fn(response: Response) {
    assert response.status == 400
    assert set_cookie(response, "__Host-kumoren") == None
  }
  refused(return(ctx, "", state, "good"))
  refused(return(ctx, mine, foreign, "good"))
  refused(return(ctx, mine, "", "good"))
  refused(return(ctx, mine <> "x", state, "good"))
  refused(get(ctx, callback(ctx) <> "?code=good", mine))
  refused(get(ctx, callback(ctx), mine))
  assert process.receive(codes, 0) == Error(Nil)
}

/// A browser may keep a cookie longer than we asked, so the end is inside it.
pub fn a_return_that_comes_too_late_is_refused_test() -> Nil {
  let ctx = company(process.new_subject())
  let attempt = people.new_attempt()
  let return_with_end = fn(end) {
    let name = "__Host-kumoren_attempt"
    let value = end <> ":" <> people.attempt_to_text(attempt)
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
    return(ctx, kept, people.attempt_state(attempt), "good").status
  }
  assert return_with_end("1700000000") == 400
  assert return_with_end("99999999999") == 303
}

pub fn a_return_works_once_test() -> Nil {
  let codes = process.new_subject()
  let ctx = company(codes)
  let #(attempt, state) = begin(ctx)
  let first = return(ctx, attempt, state, "good")
  assert first.status == 303
  let assert Some(spent) = set_cookie(first, "__Host-kumoren_attempt")
  assert string.contains(spent, "Max-Age=0")
  // The browser forgets the cookie, a thief does not.
  assert return(ctx, attempt, state, "good").status == 400
  assert process.receive(codes, 0) == Ok("good")
  assert process.receive(codes, 0) == Error(Nil)
}

pub fn a_refusal_of_the_provider_gives_no_session_test() -> Nil {
  let ctx = company(process.new_subject())
  let outcome = fn(code) {
    let #(attempt, state) = begin(ctx)
    let response = return(ctx, attempt, state, code)
    assert set_cookie(response, "__Host-kumoren") == None
    response.status
  }
  assert outcome("replayed") == 403
  assert outcome("silent") == 503
  let error = fn(error) {
    let #(attempt, state) = begin(ctx)
    let query = uri.query_to_string([#("state", state), #("error", error)])
    get(ctx, callback(ctx) <> "?" <> query, attempt).status
  }
  assert error("access_denied") == 403
  assert error("temporarily_unavailable") == 503
}

pub fn the_web_interface_gets_only_a_sign_in_failure_code_test() -> Nil {
  let ui = web_ui.Ui("", "index", "default-src 'none'")
  let ctx = Context(..company(process.new_subject()), web_ui: Some(ui))
  let failed = fn(response: Response, code) {
    assert response.status == 303
    assert response.get_header(response, "location")
      == Ok("/app/?signin=" <> code)
    assert set_cookie(response, "__Host-kumoren") == None
    let assert Some(spent) = set_cookie(response, "__Host-kumoren_attempt")
    assert string.contains(spent, "Max-Age=0")
  }
  failed(get(ctx, callback(ctx) <> "?signin=refused", ""), "start_again")
  let outcome = fn(code) {
    let #(attempt, state) = begin(ctx)
    return(ctx, attempt, state, code)
  }
  failed(outcome("private detail"), "refused")
  failed(outcome("silent"), "no_answer")
  let waiting = Context(..ctx, door: people.ApprovedOnly(None))
  let #(attempt, state) = begin(waiting)
  failed(return(waiting, attempt, state, "good"), "waiting")
  let me = get(ctx, "/api/v1/me", sign_in(ctx))
  let assert Ok(id) =
    json.parse(
      simulate.read_body(me),
      decode.at(["person", "id"], decode.string),
    )
  let assert Ok(Nil) =
    people.disable(ctx.people, person_id: id, by: audit.Installation)
  failed(outcome("good"), "disabled")
}

/// Nothing in the request chooses where a fresh session goes.
pub fn no_address_from_outside_is_followed_test() -> Nil {
  let ctx = company(process.new_subject())
  let #(attempt, state) = begin(ctx)
  let query =
    uri.query_to_string([
      #("state", state),
      #("code", "good"),
      #("next", "https://evil.example"),
      #("redirect_uri", "https://evil.example"),
    ])
  let response = get(ctx, callback(ctx) <> "?" <> query, attempt)
  assert response.get_header(response, "location") == Ok("/")
}

/// The new interface asks to be returned to. It can name itself and nothing else.
pub fn a_sign_in_returns_to_the_interface_that_began_it_test() -> Nil {
  let ctx = company(process.new_subject())
  let returned_to = fn(query) {
    let begun = get(ctx, "/login/company" <> query, "")
    let assert Ok(address) = response.get_header(begun, "location")
    let assert Ok(#("", state)) = string.split_once(address, page)
    let attempt = cookie(begun, "__Host-kumoren_attempt")
    let response = return(ctx, attempt, state, "good")
    response.get_header(response, "location")
  }
  assert returned_to("?to=app") == Ok("/app/")
  assert returned_to("") == Ok("/")
  assert returned_to("?to=https://evil.example") == Ok("/")
  assert returned_to("?to=//evil.example") == Ok("/")
}

/// The names of the local user are free for a person of the company: they lead
/// to conversations of their own.
pub fn a_person_of_a_company_sees_only_their_own_test() -> Nil {
  let ctx = company(process.new_subject())
  let id = support.fresh("private")
  let assert #(202, _) = support.message(ctx, id, "secret question")
  let session = sign_in(ctx)
  let foreign = get(ctx, "/session/" <> id, session)
  let absent = get(ctx, "/session/" <> support.fresh("absent"), session)
  assert foreign.status == 404
  assert simulate.read_body(foreign) == simulate.read_body(absent)
  assert get(ctx, "/session/" <> id, "").status == 401
  let html = simulate.read_body(get(ctx, "/", session))
  assert string.contains(html, "/ask")
  let asked = ask(ctx, session, html, id)
  assert asked.status == 303
  assert response.get_header(asked, "location") == Ok("/session/" <> id)
  let own = simulate.read_body(get(ctx, "/session/" <> id, session))
  assert string.contains(own, "let me in")
  assert !string.contains(own, "secret question")
}

fn ask(ctx: Context, session: String, html: String, id: String) -> Response {
  simulate.request(Post, "/ask")
  |> simulate.header("cookie", session)
  |> simulate.form_body([
    #("csrf", hidden(html, "csrf")),
    #("id", id),
    #("question", "let me in"),
    #("key", string.repeat("AB", 32)),
  ])
  |> router.handle(ctx)
}

pub fn two_people_of_a_company_ask_next_to_a_sandbox_test() -> Nil {
  support.drain(company(process.new_subject()))
  let claim_of_a_new_person = fn() {
    // Each stand-in of a company confirms a person of its own.
    let ctx = support.with_sandboxes(company(process.new_subject()))
    let session = sign_in(ctx)
    let html = simulate.read_body(get(ctx, "/", session))
    assert ask(ctx, session, html, support.fresh("mine")).status == 303
    let #(_, body) = support.claim_until(ctx, "let me in", 1)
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
  let company = company(process.new_subject())
  let local = Context(..company, company: None)
  assert get(local, "/login/company", "").status == 404
  assert get(local, callback(local) <> "?state=a&code=good", "").status == 404
  let token = [#("token", support.access_token)]
  let post =
    simulate.request(Post, "/login")
    |> simulate.form_body(token)
    |> router.handle(company)
  assert post.status == 404
  // A cookie without the prefix may come from a neighbour host.
  let assert Ok(#(_, value)) = string.split_once(sign_in(company), "=")
  let planted = get(company, "/", "kumoren=" <> value)
  assert !string.contains(simulate.read_body(planted), "Signed in")
}

pub fn a_cookie_that_we_never_gave_is_nobody_test() -> Nil {
  let ctx = company(process.new_subject())
  let made_up =
    crypto.strong_random_bytes(32) |> bit_array.base64_url_encode(False)
  let as_cookie =
    "__Host-kumoren=" <> bit_array.base64_encode(<<made_up:utf8>>, False)
  use cookie <- list.each([as_cookie, "__Host-kumoren=", "__Host-kumoren=%%"])
  assert get(ctx, "/session/any", cookie).status == 401
  assert option.is_none(set_cookie(get(ctx, "/", cookie), "__Host-kumoren"))
}
