//// Same-origin forms for the single local user. Only a signed, short-lived
//// browser nonce goes into the cookie, never the API credential.

import gleam/bit_array
import gleam/crypto
import gleam/http
import gleam/http/response
import gleam/int
import gleam/list
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/pages
import hub/reply
import hub/session_api
import wisp.{type Request, type Response}

const lifetime = 3600

const cookie = "kumoren"

pub fn handle(request: Request, ctx: Context) -> Response {
  route(request, ctx)
  |> response.set_header(
    "content-security-policy",
    "default-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
  )
  |> response.set_header("cache-control", "no-store")
  |> response.set_header("referrer-policy", "no-referrer")
  |> response.set_header("x-content-type-options", "nosniff")
}

fn nonce() -> String {
  crypto.strong_random_bytes(32) |> bit_array.base16_encode
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

fn issue(
  request: Request,
  role: String,
  page: fn(String) -> Response,
) -> Response {
  let csrf = nonce()
  let value = role <> ":" <> int.to_string(now() + lifetime) <> ":" <> csrf
  page(csrf) |> wisp.set_cookie(request, cookie, value, wisp.Signed, lifetime)
}

fn read(request: Request) -> Result(#(String, String), Nil) {
  case wisp.get_cookie(request, cookie, wisp.Signed) {
    Ok(value) ->
      case string.split(value, ":") {
        [role, expiry, csrf] -> {
          let time = now()
          case int.parse(expiry) {
            Ok(end) if end > time -> Ok(#(role, csrf))
            _ -> Error(Nil)
          }
        }
        _ -> Error(Nil)
      }
    Error(_) -> Error(Nil)
  }
}

fn route(request: Request, ctx: Context) -> Response {
  case wisp.path_segments(request), read(request) {
    [], Ok(#("user", csrf)) -> {
      use <- wisp.require_method(request, http.Get)
      pages.question(csrf, nonce())
    }
    [], _ -> {
      use <- wisp.require_method(request, http.Get)
      issue(request, "guest", pages.login)
    }
    ["login"], Ok(#("guest", csrf)) -> {
      use fields <- form(request, csrf)
      case list.key_find(fields, "token") {
        Ok(token) ->
          case matches(token, ctx.access_token) {
            True -> issue(request, "user", fn(_) { wisp.redirect("/") })
            False -> pages.denied()
          }
        Error(_) -> pages.denied()
      }
    }
    ["login"], _ -> wisp.html_response("Invalid form", 403)
    ["ask"], Ok(#("user", csrf)) -> {
      use fields <- form(request, csrf)
      ask(ctx, fields)
    }
    ["session", id], Ok(#("user", _)) -> {
      use <- wisp.require_method(request, http.Get)
      session_api.with_session(ctx, id, pages.session)
    }
    _, _ -> pages.denied()
  }
}

fn matches(a: String, b: String) -> Bool {
  crypto.secure_compare(bit_array.from_string(a), bit_array.from_string(b))
}

type Fields =
  List(#(String, String))

fn form(
  request: Request,
  csrf: String,
  next: fn(Fields) -> Response,
) -> Response {
  use <- wisp.require_method(request, http.Post)
  use <- wisp.require_content_type(request, "application/x-www-form-urlencoded")
  use data <- wisp.require_form(request)
  case list.key_find(data.values, "csrf") {
    Ok(value) ->
      case matches(value, csrf) {
        True -> next(data.values)
        False -> wisp.html_response("Invalid form", 403)
      }
    Error(_) -> wisp.html_response("Invalid form", 403)
  }
}

// One random session per form, so replaying a POST reuses the message key.
fn ask(ctx: Context, fields: Fields) -> Response {
  case list.key_find(fields, "id"), list.key_find(fields, "question") {
    Ok(id), Ok(text) ->
      case bit_array.base16_decode(id) {
        Ok(<<_:bytes-size(32)>>) ->
          case ctx.accept_message(id, id, text) {
            Ok(_) -> wisp.redirect("/session/" <> id)
            Error(reason) -> reply.refuse(reason)
          }
        _ -> wisp.bad_request("Invalid session")
      }
    _, _ -> wisp.bad_request("Missing question or session")
  }
}
