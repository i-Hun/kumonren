//// After the sign-in of a company the hub connects a person to all servers that
//// want a key of theirs, one after another. A signed cookie says that it is on the
//// way and which servers were tried. Only a sign-in sets it.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie
import hub/context.{type Context}
import hub/cookies
import wisp.{type Request, type Response}

/// Where it goes on after each server.
pub const path = "/app/accounts"

pub const home = "/app/"

const name = "kumonren_accounts"

/// A person who left in the middle is not led on much later.
const seconds = 600

/// So long the browser remembers where it stopped.
const remembered_seconds = 2_592_000

/// The local user has no sign-in that a provider could know.
fn is_possible(context: Context) -> Bool {
  let callback = option.then(context.mcp, fn(mcp) { mcp.callback })
  option.is_some(context.company) && option.is_some(callback)
}

/// The next page after a sign-in, possibly by way of a silent grant.
pub fn begin(
  request: Request,
  context: Context,
  next: fn(String) -> Response,
) -> Response {
  use <- bool.lazy_guard(!is_possible(context), fn() { next(home) })
  // A provider that never sent the browser back may be broken. Skip it once,
  // even when the previous run has expired.
  let tried = case cookies.signed(request, context, name) {
    Some(stamped) -> {
      let value = string.split_once(stamped, ":") |> result.unwrap(#("", ""))
      case parse(value.1) {
        [last, ..] -> [last]
        [] -> []
      }
    }
    None -> []
  }
  keep(next(path), request, tried)
}

pub fn keep(
  response: Response,
  request: Request,
  tried: List(String),
) -> Response {
  let value = string.join(tried, ",")
  cookies.put(
    response,
    request,
    cookies.OfCompany,
    name,
    attempt_cookie.stamp(value, seconds),
    remembered_seconds,
  )
}

pub fn read(request: Request, context: Context) -> Option(List(String)) {
  cookies.signed(request, context, name)
  |> option.then(attempt_cookie.unstamp)
  |> option.map(parse)
}

fn parse(value: String) -> List(String) {
  // No name of a server is empty or has a comma.
  case value {
    "" -> []
    _ -> string.split(value, ",")
  }
}

pub fn clear(
  response: Response,
  request: Request,
  context: Context,
) -> Response {
  use <- bool.guard(!is_possible(context), response)
  cookies.put(response, request, cookies.OfCompany, name, "", 0)
}
