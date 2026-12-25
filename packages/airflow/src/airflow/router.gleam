//// HTTP: a small OAuth provider for the hub, and MCP for its gateway.
////
//// The browser comes to `authorize` at the address of Airflow, so it brings the
//// cookies that Airflow gave it. A person who is not signed in there goes to the
//// sign-in of Airflow first, whatever that is, and comes back.

import airflow/api.{type Site}
import airflow/protocol
import airflow/session.{type Cookies, type Sealer}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/http.{Get, Post}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import wisp.{type Request, type Response}

pub type Context {
  Context(
    /// The name of the MCP server.
    name: String,
    site: Site,
    send: api.Send,
    sealer: Sealer,
    /// Seconds since 1970.
    now: fn() -> Int,
    /// The path of Airflow at the address that people open, or nothing.
    base_path: String,
    /// Where Airflow begins a sign-in, without `base_path`.
    login_path: String,
    /// The address of the hub to which codes go, and nowhere else.
    return_to: String,
  )
}

/// The name of the hub as a client. It has no secret (ADR-0063).
pub const client = "kumonren"

const code_seconds = 60

/// The hub takes no longer key.
const key_limit = 8192

/// A call may begin with a key that is about to end.
const grace_seconds = 60

/// Airflow ends a session sooner: after 30 days in Airflow 2, after one in 3.
const refresh_seconds = 5_184_000

const body_limit = 1_000_000

/// In the address after the sign-in at Airflow, so that nobody goes there twice.
const returned = "signed_in"

type Page {
  Authorize
  Token
  Mcp
}

/// Where the gateway calls the server with this name.
pub fn mcp_path(name: String) -> List(String) {
  ["airflow", name, "mcp"]
}

pub fn handle(request: Request, contexts: List(Context)) -> Response {
  let request = wisp.set_max_body_size(request, body_limit)
  let path = wisp.path_segments(request)
  let found = {
    use context <- list.find_map(contexts)
    let ours =
      list.append(uri.path_segments(context.base_path), [
        "kumonren",
        context.name,
      ])
    [
      #(list.append(ours, ["authorize"]), Authorize),
      #(list.append(ours, ["token"]), Token),
      #(mcp_path(context.name), Mcp),
    ]
    |> list.key_find(path)
    |> result.map(fn(page) { #(page, context) })
  }
  case found {
    Error(Nil) -> wisp.not_found()
    Ok(#(page, context)) ->
      case page, request.method {
        Authorize, Get -> authorize(request, context)
        Token, Post -> token(request, context)
        Mcp, Post -> mcp(request, context)
        Authorize, _ -> wisp.method_not_allowed([Get])
        Token, _ | Mcp, _ -> wisp.method_not_allowed([Post])
      }
  }
}

fn authorize(request: Request, context: Context) -> Response {
  let query = wisp.get_query(request)
  let given = fn(name) { list.key_find(query, name) |> result.unwrap("") }
  let return_to = context.return_to
  let challenge = given("code_challenge")
  let is_whole =
    given("response_type") == "code"
    && given("redirect_uri") == return_to
    && given("client_id") == client
    && given("code_challenge_method") == "S256"
    && string.length(challenge) == 43
  use <- bool.guard(!is_whole, page(400, "This is not a request of Kumonren."))
  let cookies = request.get_cookies(request) |> session.pick
  case api.check(context.site, context.send, cookies) {
    Ok(api.Known(now: cookies, ..)) -> {
      let until = context.now() + code_seconds
      case
        session.seal(
          context.sealer,
          session.Code(return_to:, challenge:),
          cookies,
          until:,
        )
      {
        Some(code) ->
          [#("code", code), #("state", given("state"))]
          |> uri.query_to_string
          |> string.append(return_to <> "?", _)
          |> wisp.redirect
        None -> page(500, "Kumonren cannot keep this sign-in.")
      }
    }
    Error(api.NotSignedIn) ->
      case given(returned) {
        "" -> {
          let back =
            context.base_path
            <> "/kumonren/"
            <> context.name
            <> "/authorize?"
            <> uri.query_to_string([#(returned, "yes"), ..query])
          let next = uri.query_to_string([#("next", back)])
          wisp.redirect(context.base_path <> context.login_path <> "?" <> next)
        }
        _ -> without(return_to, given("state"), "access_denied")
      }
    Error(api.Refused(..)) | Error(api.Silent) ->
      without(return_to, given("state"), "temporarily_unavailable")
  }
}

/// The hub goes on without this server.
fn without(return_to: String, state: String, reason: String) -> Response {
  [#("error", reason), #("state", state)]
  |> uri.query_to_string
  |> string.append(return_to <> "?", _)
  |> wisp.redirect
}

fn token(request: Request, context: Context) -> Response {
  use form <- wisp.require_form(request)
  let given = fn(name) { list.key_find(form.values, name) |> result.unwrap("") }
  let Context(sealer:, now:, ..) = context
  let opened = case given("grant_type") {
    "authorization_code" -> {
      let challenge =
        crypto.hash(crypto.Sha256, <<given("code_verifier"):utf8>>)
        |> bit_array.base64_url_encode(False)
      session.Code(return_to: given("redirect_uri"), challenge:)
      |> session.open(sealer, _, given("code"), now: now())
      |> option.to_result("invalid_grant")
    }
    "refresh_token" ->
      session.open(sealer, session.Refresh, given("refresh_token"), now: now())
      |> option.to_result("invalid_grant")
    _ -> Error("unsupported_grant_type")
  }
  case opened {
    Error(code) -> problem(400, code)
    Ok(cookies) ->
      case api.check(context.site, context.send, cookies) {
        Ok(known) -> grant(context, known)
        Error(api.NotSignedIn) -> problem(400, "invalid_grant")
        Error(api.Refused(..)) | Error(api.Silent) ->
          problem(503, "temporarily_unavailable")
      }
  }
}

fn grant(context: Context, known: api.Known) -> Response {
  let Context(sealer:, now:, ..) = context
  let seconds = session.seconds(known.now)
  let sealed = {
    use access <- option.then(session.seal(
      sealer,
      session.Access,
      known.now,
      until: now() + seconds + grace_seconds,
    ))
    use refresh <- option.map(session.seal(
      sealer,
      session.Refresh,
      known.later,
      until: now() + refresh_seconds,
    ))
    #(access, refresh)
  }
  case sealed {
    None -> problem(500, "server_error")
    Some(#(access, refresh)) -> {
      case string.length(access) > key_limit {
        True ->
          wisp.log_error(
            "the cookies of a person in Airflow are too long for the hub",
          )
        False -> Nil
      }
      json.object([
        #("access_token", json.string(access)),
        #("refresh_token", json.string(refresh)),
        #("token_type", json.string("Bearer")),
        #("expires_in", json.int(seconds)),
      ])
      |> answer(200)
      |> wisp.set_header("cache-control", "no-store")
    }
  }
}

fn mcp(request: Request, context: Context) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, protocol.decoder()) {
    Error(_) -> problem(400, "invalid_request")
    Ok(asked) ->
      case
        protocol.answer(
          asked,
          context.site,
          context.send,
          cookies(request, context),
        )
      {
        protocol.Reply(reply) -> answer(reply, 200)
        protocol.NoKey ->
          problem(401, "invalid_token")
          |> wisp.set_header("www-authenticate", "Bearer")
      }
  }
}

fn cookies(request: Request, context: Context) -> Option(Cookies) {
  let given =
    request.get_header(request, "authorization")
    |> result.try(string.split_once(_, " "))
  case given {
    Ok(#(kind, sealed)) ->
      case string.lowercase(kind) == "bearer" {
        True ->
          session.open(
            context.sealer,
            session.Access,
            sealed,
            now: context.now(),
          )
        False -> None
      }
    Error(Nil) -> None
  }
}

fn problem(status: Int, code: String) -> Response {
  json.object([#("error", json.string(code))]) |> answer(status)
}

fn answer(body: Json, status: Int) -> Response {
  json.to_string(body) |> wisp.json_response(status)
}

fn page(status: Int, text: String) -> Response {
  wisp.response(status)
  |> wisp.set_header("content-type", "text/plain; charset=utf-8")
  |> wisp.string_body(text)
}
