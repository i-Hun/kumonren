//// The cookies of a browser: how they are named, protected and how long they
//// count.

import gleam/http
import gleam/http/request.{Request}
import gleam/int
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import wisp.{type Request, type Response}

/// The random secret of a session.
pub const session = "kumoren"

/// What a browser takes along to the provider.
pub const attempt = "kumoren_attempt"

/// Holds the form key of the page where the local user signs in.
pub const guest = "kumoren_guest"

/// With a company the hub is behind HTTPS, and `__Host-` makes the browser refuse
/// a cookie that another host of the same domain planted. The local user may come
/// through plain HTTP on this computer, where browsers take no such cookie.
pub fn put(
  response: Response,
  request: Request,
  ctx: Context,
  name: String,
  value: String,
  seconds: Int,
) -> Response {
  let request = case ctx.company {
    Some(_) -> Request(..request, scheme: http.Https)
    None -> request
  }
  wisp.set_cookie(
    response,
    request,
    full_name(ctx, name),
    value,
    security(name),
    seconds,
  )
}

pub fn read(
  request: Request,
  ctx: Context,
  name: String,
) -> Result(String, Nil) {
  wisp.get_cookie(request, full_name(ctx, name), security(name))
}

fn full_name(ctx: Context, name: String) -> String {
  case ctx.company {
    Some(_) -> "__Host-" <> name
    None -> name
  }
}

/// The secret of a session is checked against the database.
fn security(name: String) -> wisp.Security {
  case name == session {
    True -> wisp.PlainText
    False -> wisp.Signed
  }
}

/// The end of a signed value is inside it: a browser may keep a cookie longer.
pub fn stamp(value: String, seconds: Int) -> String {
  int.to_string(now() + seconds) <> ":" <> value
}

pub fn unstamp(text: String) -> Result(String, Nil) {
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
