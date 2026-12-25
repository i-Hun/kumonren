//// An Airflow that remembers what it was asked, and the server in front of it.

import airflow_mcp/airflow.{type Version}
import airflow_mcp/router.{type Context, Context}
import airflow_mcp/session
import ffi
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Post}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri
import wisp.{type Response}
import wisp/simulate

pub const hub = "https://hub.test/connections/callback/airflow"

pub const verifier = "a-verifier-that-only-the-hub-knows-0123456789"

pub type Asked {
  Asked(method: String, url: String, cookie: String, body: String)
}

/// Airflow knows the session `ada`, and gives a newer one with the first answer.
pub fn context(
  version: Version,
  asked: Subject(Asked),
  answers: fn(String, String) -> #(Int, String),
) -> Context {
  let send = fn(method, url, headers, _) {
    let text = fn(body) {
      let assert Ok(text) = bit_array.to_string(body)
      text
    }
    let #(method, body) = case method {
      ffi.HttpGet -> #("GET", "")
      ffi.HttpPost(body:, ..) -> #("POST", text(body))
      ffi.HttpPatch(body:, ..) -> #("PATCH", text(body))
      ffi.HttpPut(..) | ffi.HttpDelete -> #("another", "")
    }
    let assert Ok(cookie) = list.key_find(headers, "cookie")
    process.send(asked, Asked(method:, url:, cookie:, body:))
    let #(status, body) = case string.contains(cookie, "=ada") {
      True -> answers(method, url)
      False -> #(403, "")
    }
    Ok(#(status, [], <<body:utf8>>))
  }
  Context(
    site: airflow.Site(version:, url: "http://airflow:8080"),
    send:,
    sealer: session.sealer("0123456789abcdef0123456789abcdef"),
    now: fn() { 1000 },
    base_path: "",
    login_path: "/login/keycloak",
    return_to: "https://hub.test/connections/callback/",
  )
}

pub fn authorize(
  context: Context,
  cookie: Option(String),
  changed: List(#(String, String)),
) -> Response {
  let challenge =
    crypto.hash(crypto.Sha256, <<verifier:utf8>>)
    |> bit_array.base64_url_encode(False)
  let query =
    [
      #("response_type", "code"),
      #("client_id", "kumoren"),
      #("redirect_uri", hub),
      #("state", "s1"),
      #("code_challenge", challenge),
      #("code_challenge_method", "S256"),
      #("resource", "http://airflow-mcp:4200/mcp"),
    ]
    |> list.fold(changed, _, fn(query, change) {
      list.key_set(query, change.0, change.1)
    })
    |> uri.query_to_string
  let request = simulate.browser_request(Get, "/kumoren/authorize?" <> query)
  case cookie {
    Some(cookie) -> simulate.header(request, "cookie", cookie)
    None -> request
  }
  |> router.handle(context)
}

/// The query of the address to which an answer leads, and the address without it.
pub fn leads(response: Response) -> #(String, List(#(String, String))) {
  assert response.status == 303
  let assert Ok(address) = list.key_find(response.headers, "location")
  let assert Ok(#(address, query)) = string.split_once(address, "?")
  let assert Ok(query) = uri.parse_query(query)
  #(address, query)
}

pub fn token(
  context: Context,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let response =
    simulate.request(Post, "/kumoren/token")
    |> simulate.form_body(fields)
    |> router.handle(context)
  #(response.status, simulate.read_body(response))
}

pub fn exchange(context: Context, code: String) -> #(Int, String) {
  token(context, [
    #("grant_type", "authorization_code"),
    #("code", code),
    #("redirect_uri", hub),
    #("code_verifier", verifier),
    #("client_id", "kumoren"),
  ])
}

pub fn mcp(
  context: Context,
  key: Option(String),
  method: String,
  params: List(#(String, Json)),
) -> #(Int, String) {
  let request =
    simulate.request(Post, "/mcp")
    |> simulate.json_body(
      json.object([
        #("jsonrpc", json.string("2.0")),
        #("id", json.int(7)),
        #("method", json.string(method)),
        #("params", json.object(params)),
      ]),
    )
  let response =
    case key {
      Some(key) -> simulate.header(request, "authorization", "Bearer " <> key)
      None -> request
    }
    |> router.handle(context)
  #(response.status, simulate.read_body(response))
}
