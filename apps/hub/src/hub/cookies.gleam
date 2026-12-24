//// The cookies of the hub: their names, how they are set and how they are read.

import gleam/bit_array
import gleam/http
import gleam/http/request.{type Request as HttpRequest, Request}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import hub/context.{type Context}
import people
import wisp.{type Request, type Response}

const session_cookie = "kumoren"

/// The secret of the session of this browser. The request may come from Wisp or
/// from Mist.
pub fn session(request: HttpRequest(body), ctx: Context) -> Option(String) {
  let found =
    request.get_cookies(request)
    |> list.key_find(name(session_cookie, option.is_some(ctx.company)))
  // As `wisp.set_cookie` writes a plain value.
  found
  |> result.try(bit_array.base64_decode)
  |> result.try(bit_array.to_string)
  |> option.from_result
}

/// Signs the browser in: `secret` is all that it needs from now on.
pub fn keep_session(
  response: Response,
  request: Request,
  ctx: Context,
  secret: String,
) -> Response {
  set_session(response, request, ctx, secret, people.session_seconds)
}

/// The browser forgets its session. The session itself does not end here.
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

/// A signed cookie of a sign-in that is on its way.
pub fn put(
  response: Response,
  request: Request,
  company: Bool,
  name: String,
  value: String,
  seconds: Int,
) -> Response {
  set(response, request, company, name, value, wisp.Signed, seconds)
}

/// The value of a cookie of `put`.
pub fn signed(
  request: Request,
  ctx: Context,
  cookie: String,
) -> Option(String) {
  let name = name(cookie, option.is_some(ctx.company))
  wisp.get_cookie(request, name, wisp.Signed) |> option.from_result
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
