//// Somebody of a company signs in once, and the hub connects them to every server
//// that wants a key of theirs, with a stand-in for the providers.

import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/http.{type Method, Delete, Get, Post}
import gleam/http/response
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import hub/api_session_support
import hub/company_people
import hub/context.{type Context}
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/router
import hub/support
import hub/web_ui
import mcp_hub
import people
import wisp.{type Request, type Response}
import wisp/simulate

type Cookies =
  Dict(String, String)

/// A hub of a company with three servers. For the last one a person presses a
/// button.
fn with_servers(run: fn(Context, #(String, String, String)) -> Nil) -> Nil {
  use hub <- tools_support.hub(Works)
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name: "Ann", refresh_token: Some("r"))
  let provider =
    company_people.provider(300, fn(_) { Ok(word) }, fn(_) { Ok(word) })
  let at_sign_in = tools_support.personal(tools_support.text("ask"))
  let pressed = tools_support.by_button(tools_support.text("ask"))
  let names = #(hub.server <> "-a", hub.server <> "-b", hub.server)
  tools_support.publish(Hub(..hub, server: names.0), at_sign_in)
  tools_support.publish(Hub(..hub, server: names.1), at_sign_in)
  tools_support.publish(hub, pressed)
  run(company_people.hub_of(hub.context, provider), names)
  switch_off(hub, names.0)
  switch_off(hub, names.1)
}

fn switch_off(hub: Hub, name: String) -> Nil {
  let assert Ok(Nil) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.db),
      scope: "company",
      name:,
      to: mcp_hub.off,
      person: "local",
    )
  Nil
}

/// A browser: it sends its cookies and keeps those of the answer.
fn send(
  context: Context,
  cookies: Cookies,
  request: Request,
) -> #(Response, Cookies) {
  let header =
    dict.to_list(cookies)
    |> list.map(fn(cookie) { cookie.0 <> "=" <> cookie.1 })
    |> string.join("; ")
  let response =
    api_session_support.with_cookie(request, header) |> router.handle(context)
  let kept =
    list.key_filter(response.headers, "set-cookie")
    |> list.reverse
    |> list.fold(cookies, fn(cookies, header) {
      let assert Ok(#(cookie, rest)) = string.split_once(header, ";")
      let assert Ok(#(name, value)) = string.split_once(cookie, "=")
      case string.contains(rest, "Max-Age=0") {
        True -> dict.delete(cookies, name)
        False -> dict.insert(cookies, name, value)
      }
    })
  #(response, kept)
}

fn open(
  context: Context,
  cookies: Cookies,
  path: String,
) -> #(Response, Cookies) {
  send(context, cookies, simulate.request(Get, path))
}

fn location(response: Response) -> String {
  assert response.status == 303
  let assert Ok(address) = response.get_header(response, "location")
  address
}

fn sign_in(context: Context, begin: String) -> #(String, Cookies) {
  sign_in_again(context, dict.new(), begin)
}

fn sign_in_again(
  context: Context,
  cookies: Cookies,
  begin: String,
) -> #(String, Cookies) {
  let #(led, cookies) = open(context, cookies, begin)
  let assert Ok(#("", state)) =
    string.split_once(location(led), company_people.sign_in_page)
  let #(back, cookies) =
    open(context, cookies, "/auth/callback?code=good&state=" <> state)
  #(location(back), cookies)
}

/// Where the page leads the browser by itself: the server and the state.
fn passes(response: Response) -> #(String, String) {
  assert response.status == 200
  let assert Ok("0; url=" <> address) = response.get_header(response, "refresh")
  provider(address)
}

fn provider(address: String) -> #(String, String) {
  let assert Ok(address) = uri.parse(address)
  assert address.host == Some("login.example")
  let assert Some(query) = address.query
  let assert Ok(query) = uri.parse_query(query)
  let assert Ok(back) = list.key_find(query, "redirect_uri")
  let assert Ok(state) = list.key_find(query, "state")
  let assert "https://hub.example/connections/callback/" <> server = back
  #(server, state)
}

fn return(server: String, state: String, word: String) -> String {
  "/connections/callback/"
  <> server
  <> "?"
  <> word
  <> "&state="
  <> uri.percent_encode(state)
}

fn connected(context: Context, cookies: Cookies) -> List(String) {
  let assert Some(mcp) = context.mcp
  let #(me, _) = open(context, cookies, "/api/v1/me")
  let assert Ok(#(_, rest)) =
    string.split_once(simulate.read_body(me), "\"id\":\"")
  let assert Ok(#(person, _)) = string.split_once(rest, "\"")
  let assert Ok(kept) = mcp.keys.connected(person)
  list.map(kept, fn(one) { one.0 }) |> list.sort(string.compare)
}

const advance_path = "/api/v1/login/accounts"

pub fn the_web_interface_advances_only_a_signed_run_test() -> Nil {
  use context, #(first, second, _) <- with_servers
  let ui = web_ui.Ui("", "index", "default-src 'none'")
  let context = context.Context(..context, web_ui: Some(ui))
  let #(next, cookies) = sign_in(context, "/login/company?to=app")
  let #(page, unchanged) = open(context, cookies, next <> "?to=//evil.example")
  assert location(page) == "/app/accounts"
  assert unchanged == cookies
  let #(me, _) = open(context, cookies, "/api/v1/me")
  let key = support.text_of(simulate.read_body(me), "form_key")
  let request =
    simulate.request(Post, advance_path <> "?address=//evil.example")
  let #(refused, after) = send(context, cookies, request)
  assert refused.status == 403
  assert after == cookies
  let request = api_session_support.with_key(request, key)
  let nobody = dict.delete(cookies, "__Host-kumoren")
  assert send(context, nobody, request).0.status == 401
  let advance = fn(cookies) {
    let #(answer, after) = send(context, cookies, request)
    assert answer.status == 200
    assert response.get_header(answer, "cache-control") == Ok("no-store")
    #(simulate.read_body(answer), after)
  }
  let without = dict.delete(cookies, "__Host-kumoren_accounts")
  assert advance(without) == #("{\"address\":\"/app/\"}", without)
  let #(step, cookies) = advance(cookies)
  assert support.text_of(step, "server") == first
  assert provider(support.text_of(step, "address")).0 == first
  // Go on without the first provider.
  let #(step, cookies) = advance(cookies)
  assert support.text_of(step, "server") == second
  let #(server, state) = provider(support.text_of(step, "address"))
  assert server == second
  let #(back, cookies) =
    open(context, cookies, return(server, state, "code=good"))
  let #(page, cookies) = open(context, cookies, location(back))
  assert location(page) == "/app/accounts"
  let #(done, cookies) = advance(cookies)
  assert done == "{\"address\":\"/app/\"}"
  assert !dict.has_key(cookies, "__Host-kumoren_accounts")
  assert connected(context, cookies) == [second]
}

pub fn one_sign_in_connects_every_account_test() -> Nil {
  use #(begin, home) <- list.each([
    #("/login/company", "/"),
    #("/login/company?to=app", "/app/"),
  ])
  use context, #(first, second, _) <- with_servers
  let #(next, cookies) = sign_in(context, begin)
  assert next == "/login/accounts"
  let #(page, cookies) = open(context, cookies, next)
  let #(server, state) = passes(page)
  assert server == first
  let #(back, cookies) =
    open(context, cookies, return(server, state, "code=good"))
  assert location(back) == "/login/accounts"
  let #(page, cookies) = open(context, cookies, "/login/accounts")
  let #(server, state) = passes(page)
  assert server == second
  let #(back, cookies) =
    open(context, cookies, return(server, state, "code=good"))
  let #(done, cookies) = open(context, cookies, location(back))
  assert location(done) == home
  assert connected(context, cookies) == [first, second]
  // It is over: the same address does nothing more.
  let #(done, _) = open(context, cookies, "/login/accounts")
  assert location(done) == "/"
  // The keys still hold, so the next sign-in leads to no provider.
  let #(next, cookies) = sign_in(context, begin)
  let #(done, _) = open(context, cookies, next)
  assert location(done) == home
}

/// Its provider says no, or gives no answer and the person goes on.
pub fn a_server_that_fails_keeps_nobody_out_test() -> Nil {
  use context, #(first, second, _) <- with_servers
  let #(next, cookies) = sign_in(context, "/login/company")
  let #(page, cookies) = open(context, cookies, next)
  assert string.contains(
    simulate.read_body(page),
    "<a href=\"/login/accounts\">Go on without it</a>",
  )
  let #(home, _) = open(context, cookies, "/")
  assert string.contains(simulate.read_body(home), "Signed in as Ann")
  let #(server, state) = passes(page)
  assert server == first
  let #(back, cookies) =
    open(context, cookies, return(server, state, "error=access_denied"))
  let #(page, cookies) = open(context, cookies, location(back))
  let #(server, state) = passes(page)
  assert server == second
  let #(back, cookies) =
    open(context, cookies, return(server, state, "code=good"))
  let #(done, cookies) = open(context, cookies, location(back))
  assert location(done) == "/"
  assert connected(context, cookies) == [second]
}

/// The page of a provider was the end of the way, as when its settings are wrong.
pub fn a_provider_that_kept_the_browser_has_no_turn_next_time_test() -> Nil {
  use context, #(first, second, _) <- with_servers
  let begin = "/login/company"
  let #(next, cookies) = sign_in(context, begin)
  let #(page, cookies) = open(context, cookies, next)
  assert passes(page).0 == first
  let #(next, cookies) = sign_in_again(context, cookies, begin)
  let #(page, cookies) = open(context, cookies, next)
  let #(server, state) = passes(page)
  assert server == second
  let #(back, cookies) =
    open(context, cookies, return(server, state, "code=good"))
  let #(done, cookies) = open(context, cookies, location(back))
  assert location(done) == "/"
  // Once: it may work again.
  let #(next, cookies) = sign_in_again(context, cookies, begin)
  let #(page, _) = open(context, cookies, next)
  assert passes(page).0 == first
}

/// The person disconnects the server while its provider asks for a password.
pub fn a_way_that_goes_on_brings_nothing_back_test() -> Nil {
  use context, #(first, _, _) <- with_servers
  let #(next, cookies) = sign_in(context, "/login/company")
  let #(page, cookies) = open(context, cookies, next)
  let #(server, state) = passes(page)
  let #(_, cookies) = press(context, cookies, Delete, first)
  let #(back, cookies) =
    open(context, cookies, return(server, state, "code=good"))
  assert location(back) == "/login/accounts"
  assert connected(context, cookies) == []
}

/// Another site can lead a browser to any address of the hub.
pub fn only_a_sign_in_starts_it_test() -> Nil {
  use context, _ <- with_servers
  let #(_, cookies) = sign_in(context, "/login/company")
  let without = dict.delete(cookies, "__Host-kumoren_accounts")
  let #(led, after) = open(context, without, "/login/accounts")
  assert location(led) == "/"
  assert after == without
  let nobody = dict.delete(cookies, "__Host-kumoren")
  let #(led, _) = open(context, nobody, "/login/accounts")
  assert led.status == 401
  assert response.get_header(led, "refresh") == Error(Nil)
}

/// A button of the page of the connections.
fn press(
  context: Context,
  cookies: Cookies,
  method: Method,
  server: String,
) -> #(String, Cookies) {
  let #(me, _) = open(context, cookies, "/api/v1/me")
  let assert Ok(#(_, rest)) =
    string.split_once(simulate.read_body(me), "\"form_key\":\"")
  let assert Ok(#(key, _)) = string.split_once(rest, "\"")
  let #(response, cookies) =
    simulate.request(method, "/api/v1/connections/" <> server)
    |> api_session_support.with_key(key)
    |> send(context, cookies, _)
  assert response.status == 200
  #(simulate.read_body(response), cookies)
}

fn connect(context: Context, cookies: Cookies, server: String) -> Nil {
  let #(begun, cookies) = press(context, cookies, Post, server)
  let assert Ok(#(_, rest)) = string.split_once(begun, "state=")
  let assert Ok(#(state, _)) = string.split_once(rest, "&")
  let #(back, _) = open(context, cookies, return(server, state, "code=good"))
  assert location(back) == "/app/connections?result=connected"
}

/// The person left the way in the middle and pressed a button on the page.
pub fn a_button_leads_back_to_its_page_test() -> Nil {
  use context, #(_, _, pressed) <- with_servers
  let #(next, cookies) = sign_in(context, "/login/company")
  let #(_, cookies) = open(context, cookies, next)
  connect(context, cookies, pressed)
  assert connected(context, cookies) == [pressed]
}

/// Only the person connects again what they disconnected.
pub fn a_sign_in_leaves_out_what_the_person_disconnected_test() -> Nil {
  use context, #(first, second, _) <- with_servers
  let first_of_sign_in = fn() {
    let #(next, cookies) = sign_in(context, "/login/company")
    let #(page, cookies) = open(context, cookies, next)
    #(passes(page).0, cookies)
  }
  let #(server, cookies) = first_of_sign_in()
  assert server == first
  connect(context, cookies, first)
  let #(_, cookies) = press(context, cookies, Delete, first)
  assert connected(context, cookies) == []
  let #(server, cookies) = first_of_sign_in()
  assert server == second
  connect(context, cookies, first)
  assert connected(context, cookies) == [first]
}

pub fn without_servers_a_sign_in_ends_at_home_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, _, _) = api_session_support.company(hub.context, "Ann")
  let #(next, cookies) = sign_in(context, "/login/company?to=app")
  let #(done, _) = open(context, cookies, next)
  assert location(done) == "/app/"
  let without = context.Context(..context, mcp: None)
  let #(next, _) = sign_in(without, "/login/company?to=app")
  assert next == "/app/"
}
