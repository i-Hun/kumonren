//// After the sign-in of a company the hub connects a person to all servers that
//// want a key of theirs, one after another. A signed cookie says that it is on the
//// way, which servers were tried and where the browser goes in the end. Only a
//// sign-in sets it.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie.{type Home, AwayPage, NewInterface, OldPages}
import hub/context.{type Context}
import hub/cookies
import wisp.{type Request, type Response}

/// Where it goes on after each server.
pub const path = "/login/accounts"

const name = "kumoren_accounts"

/// A person who left in the middle is not led on much later.
const seconds = 600

/// So long the browser remembers where it stopped.
const remembered_seconds = 2_592_000

pub type Run {
  Run(home: Home, tried: List(String))
}

/// The local user has no sign-in that a provider could know.
pub fn is_possible(ctx: Context) -> Bool {
  let callback = option.then(ctx.mcp, fn(mcp) { mcp.callback })
  option.is_some(ctx.company) && option.is_some(callback)
}

/// The page after the sign-in.
pub fn after(accounts: Bool, home: Home) -> String {
  use <- bool.guard(accounts, path)
  attempt_cookie.first_page(home)
}

pub fn begin(
  response: Response,
  request: Request,
  ctx: Context,
  home: Home,
) -> Response {
  use <- bool.guard(!is_possible(ctx), response)
  // The last provider of a way without an end did not send the browser back. It
  // may be broken, so it has no turn this time.
  let tried = case cookies.signed(request, ctx, name) |> option.map(open) {
    Some(Run(tried: [last, ..], ..)) -> [last]
    Some(Run(tried: [], ..)) | None -> []
  }
  keep(response, request, Run(home:, tried:))
}

pub fn keep(response: Response, request: Request, run: Run) -> Response {
  let home = case run.home {
    OldPages -> ""
    NewInterface -> "app"
    AwayPage -> "away"
  }
  let value = string.join([home, ..run.tried], ",")
  cookies.put(
    response,
    request,
    cookies.OfCompany,
    name,
    attempt_cookie.stamp(value, seconds),
    remembered_seconds,
  )
}

pub fn read(request: Request, ctx: Context) -> Option(Run) {
  cookies.signed(request, ctx, name)
  |> option.then(attempt_cookie.unstamp)
  |> option.map(parse)
}

/// Also one that is over.
fn open(stamped: String) -> Run {
  let value = string.split_once(stamped, ":") |> result.unwrap(#("", ""))
  parse(value.1)
}

fn parse(value: String) -> Run {
  // No name of a server has a comma.
  let parts = string.split(value, ",")
  let home = case list.first(parts) {
    Ok("app") -> NewInterface
    Ok("away") -> AwayPage
    Ok(_) | Error(Nil) -> OldPages
  }
  Run(home:, tried: list.drop(parts, 1))
}

pub fn clear(response: Response, request: Request, ctx: Context) -> Response {
  use <- bool.guard(!is_possible(ctx), response)
  cookies.put(response, request, cookies.OfCompany, name, "", 0)
}
