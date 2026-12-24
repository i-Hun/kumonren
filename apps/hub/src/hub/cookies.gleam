//// The cookies of the hub: their names, how they are set and how they are read.

import gleam/bit_array
import gleam/http
import gleam/http/request.{type Request as HttpRequest, Request}
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import people
import wisp.{type Request, type Response}

const session_cookie = "kumoren"

/// The secret of the session of this browser. The request may come from Wisp or
/// from Mist.
pub fn session(
  request: HttpRequest(body),
  ctx: Context,
) -> Result(String, Nil) {
  use value <- result.try(
    request.get_cookies(request)
    |> list.key_find(name(session_cookie, option.is_some(ctx.company))),
  )
  // As `wisp.set_cookie` writes a plain value.
  bit_array.base64_decode(value) |> result.try(bit_array.to_string)
}

pub fn keep_session(
  response: Response,
  request: Request,
  ctx: Context,
  secret: String,
) -> Response {
  set_session(response, request, ctx, secret, people.session_seconds)
}

pub fn clear_session(
  response: Response,
  request: Request,
  ctx: Context,
) -> Response {
  set_session(response, request, ctx, "", 0)
}

fn set_session(
  response: Response,
  request: Request,
  ctx: Context,
  value: String,
  seconds: Int,
) -> Response {
  let company = option.is_some(ctx.company)
  set(
    response,
    request,
    company,
    session_cookie,
    value,
    wisp.PlainText,
    seconds,
  )
}

/// A signed cookie of a sign-in that is on its way. Its end is inside it too: a
/// browser may keep a cookie longer.
pub fn put(
  response: Response,
  request: Request,
  company: Bool,
  name: String,
  value: String,
  seconds: Int,
) -> Response {
  let value = int.to_string(now() + seconds) <> ":" <> value
  set(response, request, company, name, value, wisp.Signed, seconds)
}

/// The value of a cookie of `put` before its end.
pub fn signed(
  request: Request,
  ctx: Context,
  cookie: String,
) -> Result(String, Nil) {
  let name = name(cookie, option.is_some(ctx.company))
  use text <- result.try(wisp.get_cookie(request, name, wisp.Signed))
  use #(end, value) <- result.try(string.split_once(text, ":"))
  use end <- result.try(int.parse(end))
  case end > now() {
    True -> Ok(value)
    False -> Error(Nil)
  }
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

/// With a company the hub is behind HTTPS, and `__Host-` makes the browser refuse
/// a cookie that another host of the same domain planted. The local user may come
/// through plain HTTP on this computer, where browsers take no such cookie.
fn name(cookie: String, company: Bool) -> String {
  case company {
    True -> "__Host-" <> cookie
    False -> cookie
  }
}

fn set(
  response: Response,
  request: Request,
  company: Bool,
  cookie: String,
  value: String,
  security: wisp.Security,
  seconds: Int,
) -> Response {
  let request = case company {
    True -> Request(..request, scheme: http.Https)
    False -> request
  }
  let name = name(cookie, company)
  wisp.set_cookie(response, request, name, value, security, seconds)
}
