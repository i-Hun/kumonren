//// The cookies of the hub: their names, how they are set and how they are read.

import gleam/bit_array
import gleam/crypto
import gleam/http
import gleam/http/request.{type Request as HttpRequest, Request}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import people
import wisp.{type Request, type Response}

const session_cookie = "kumonren"

/// The session of the emergency account at the hub of a company. It has a name of
/// its own, so no session is ever judged by the rule of the other.
const emergency_cookie = "kumonren-emergency"

/// Signs the cookie of a begun sign-in: the same in every hub and after a restart.
pub fn signing_key(access_token: String) -> String {
  crypto.hmac(<<"kumonren.hub.cookies":utf8>>, crypto.Sha256, <<
    access_token:utf8,
  >>)
  |> bit_array.base16_encode
}

/// Who signs in at this hub.
pub type Users {
  OfCompany
  LocalUser
}

/// Whose cookies this hub sets.
pub fn users(context: Context) -> Users {
  case context.company {
    Some(_) -> OfCompany
    None -> LocalUser
  }
}

/// The session of a browser: its secret, and whose account it is.
pub type Session {
  Session(secret: String, emergency: Bool)
}

/// The session of this browser. The request may come from Wisp or from Mist.
/// Only a company has an emergency account beside its people.
pub fn session(
  request: HttpRequest(body),
  context: Context,
) -> Option(Session) {
  let users = users(context)
  let of_person =
    plain(request, name(session_cookie, users))
    |> option.map(Session(_, emergency: False))
  let of_emergency = case users {
    OfCompany ->
      plain(request, name(emergency_cookie, users))
      |> option.map(Session(_, emergency: True))
    LocalUser -> None
  }
  option.or(of_person, of_emergency)
}

fn plain(request: HttpRequest(body), name: String) -> Option(String) {
  // As `wisp.set_cookie` writes a plain value.
  request.get_cookies(request)
  |> list.key_find(name)
  |> result.try(bit_array.base64_decode)
  |> result.try(bit_array.to_string)
  |> option.from_result
}

/// What the session cookie holds for this secret, as `session` reads it.
pub fn value(secret: String) -> String {
  bit_array.base64_encode(<<secret:utf8>>, False)
}

/// Signs the browser in: `secret` is all that it needs from now on.
pub fn keep_session(
  response: Response,
  request: Request,
  context: Context,
  secret: String,
) -> Response {
  set_session(response, request, context, secret, people.session_seconds)
  |> clear_emergency(request, context)
}

/// Signs the browser in with the emergency account, in place of a person.
pub fn keep_emergency(
  response: Response,
  request: Request,
  context: Context,
  secret: String,
) -> Response {
  let users = users(context)
  let seconds = people.session_seconds
  clear_session(response, request, context)
  |> set(request, users, emergency_cookie, secret, wisp.PlainText, seconds)
}

fn clear_emergency(
  response: Response,
  request: Request,
  context: Context,
) -> Response {
  case has_emergency(request, context) {
    False -> response
    True ->
      set(
        response,
        request,
        users(context),
        emergency_cookie,
        "",
        wisp.PlainText,
        0,
      )
  }
}

/// Whether the browser has the cookie, also beside the one of a person.
fn has_emergency(request: Request, context: Context) -> Bool {
  request.get_cookies(request)
  |> list.key_find(name(emergency_cookie, users(context)))
  |> result.is_ok
}

/// The browser forgets its session. The session itself does not end here.
pub fn clear_session(
  response: Response,
  request: Request,
  context: Context,
) -> Response {
  set_session(response, request, context, "", 0)
  |> clear_emergency(request, context)
}

fn set_session(
  response: Response,
  request: Request,
  context: Context,
  value: String,
  seconds: Int,
) -> Response {
  let users = users(context)
  set(response, request, users, session_cookie, value, wisp.PlainText, seconds)
}

/// A signed cookie of a sign-in that is on its way.
pub fn put(
  response: Response,
  request: Request,
  users: Users,
  name: String,
  value: String,
  seconds: Int,
) -> Response {
  set(response, request, users, name, value, wisp.Signed, seconds)
}

/// The value of a cookie of `put`.
pub fn signed(
  request: Request,
  context: Context,
  cookie: String,
) -> Option(String) {
  let name = name(cookie, users(context))
  wisp.get_cookie(request, name, wisp.Signed) |> option.from_result
}

/// With a company the hub is behind HTTPS, and `__Host-` makes the browser refuse
/// a cookie that another host of the same domain planted. The local user may come
/// through plain HTTP on this computer, where browsers take no such cookie.
fn name(cookie: String, users: Users) -> String {
  case users {
    OfCompany -> "__Host-" <> cookie
    LocalUser -> cookie
  }
}

fn set(
  response: Response,
  request: Request,
  users: Users,
  cookie: String,
  value: String,
  security: wisp.Security,
  seconds: Int,
) -> Response {
  let request = case users {
    OfCompany -> Request(..request, scheme: http.Https)
    LocalUser -> request
  }
  let name = name(cookie, users)
  wisp.set_cookie(response, request, name, value, security, seconds)
}
