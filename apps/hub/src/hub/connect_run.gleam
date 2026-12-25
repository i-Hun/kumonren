//// After the sign-in of a company the hub connects a person to all servers that
//// want a key of theirs, one after another. A signed cookie says that it is on the
//// way, which servers were tried and where the browser goes in the end. Without
//// the cookie nothing starts, so a link of another site cannot start it.

import gleam/bool
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import hub/attempt_cookie.{type Home, NewInterface, OldPages}
import hub/context.{type Context}
import hub/cookies
import wisp.{type Request, type Response}

/// Where it goes on after each server.
pub const path = "/login/accounts"

const name = "kumoren_accounts"

/// A person who left in the middle is not led on much later.
const seconds = 600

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
  keep(response, request, Run(home:, tried: []))
}

pub fn keep(response: Response, request: Request, run: Run) -> Response {
  let home = case run.home {
    OldPages -> ""
    NewInterface -> "app"
  }
  let value = string.join([home, ..run.tried], ",")
  cookies.put(
    response,
    request,
    True,
    name,
    attempt_cookie.stamp(value, seconds),
    seconds,
  )
}

pub fn read(request: Request, ctx: Context) -> Result(Run, Nil) {
  use value <- result.map(
    cookies.signed(request, ctx, name) |> result.try(attempt_cookie.unstamp),
  )
  // No name of a server has a comma.
  let parts = string.split(value, ",")
  let home = case list.first(parts) {
    Ok("app") -> NewInterface
    Ok(_) | Error(Nil) -> OldPages
  }
  Run(home:, tried: list.drop(parts, 1))
}

pub fn clear(response: Response, request: Request, ctx: Context) -> Response {
  use <- bool.guard(!is_possible(ctx), response)
  cookies.put(response, request, True, name, "", 0)
}
