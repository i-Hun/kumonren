//// An attempt at the provider: the browser leaves with it in a signed cookie and
//// comes back to the callback. The cookie also says what it went for and which
//// interface it began in.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/cookies
import people
import wisp.{type Request, type Response}

const name = "kumoren_attempt"

/// Before the attempt: the browser was sent for the background grant and not for
/// a session. No attempt starts so.
const for_grant = "grant:"

/// Before the attempt, after `for_grant`: the new interface began it.
const from_app = "app:"

/// The same, when the new interface began at its page about work while away.
const from_away = "away:"

pub type Errand {
  ForSession
  ForGrant
}

/// The interface that began, so the one that the browser returns to.
pub type Home {
  OldPages
  NewInterface
  /// The page of the new interface about work while the person is away.
  AwayPage
}

/// The first page of an interface. An address from the request would let another
/// site choose where a fresh session goes.
pub fn first_page(home: Home) -> String {
  case home {
    OldPages -> "/"
    NewInterface -> "/app/"
    AwayPage -> "/app/background"
  }
}

/// Sends the browser to the provider with a new attempt.
pub fn lead_away(
  request: Request,
  errand: Errand,
  home: Home,
  address_of: fn(people.Attempt) -> Result(String, people.Refusal),
) -> Result(Response, people.Refusal) {
  let attempt = people.new_attempt()
  use address <- result.map(address_of(attempt))
  let errand = case errand {
    ForSession -> ""
    ForGrant -> for_grant
  }
  let home = case home {
    OldPages -> ""
    NewInterface -> from_app
    AwayPage -> from_away
  }
  let seconds = people.attempt_seconds
  let value = stamp(errand <> home <> people.attempt_to_text(attempt), seconds)
  wisp.redirect(address)
  |> cookies.put(request, True, name, value, seconds)
}

/// What this browser left with. Without a cookie it is a sign-in of the old
/// pages with no attempt, which is refused.
pub fn kept(
  request: Request,
  ctx: Context,
) -> #(Errand, Home, Result(String, Nil)) {
  let value = cookies.signed(request, ctx, name) |> result.try(unstamp)
  let #(errand, value) = case after(value, for_grant) {
    Ok(rest) -> #(ForGrant, Ok(rest))
    Error(Nil) -> #(ForSession, value)
  }
  case after(value, from_app), after(value, from_away) {
    Ok(rest), _ -> #(errand, NewInterface, Ok(rest))
    _, Ok(rest) -> #(errand, AwayPage, Ok(rest))
    Error(Nil), Error(Nil) -> #(errand, OldPages, value)
  }
}

fn after(value: Result(String, Nil), mark: String) -> Result(String, Nil) {
  case result.try(value, string.split_once(_, mark)) {
    Ok(#("", rest)) -> Ok(rest)
    Ok(#(_, _)) | Error(Nil) -> Error(Nil)
  }
}

/// The attempt of this browser, the state and the code, or why there is no code.
pub fn returned(
  request: Request,
  attempt: Result(String, Nil),
) -> Result(#(people.Attempt, String, String), people.Refusal) {
  let query = wisp.get_query(request)
  case
    result.try(attempt, people.attempt_from_text),
    list.key_find(query, "state"),
    list.key_find(query, "code")
  {
    Ok(attempt), Ok(state), Ok(code) -> Ok(#(attempt, state, code))
    Ok(_), Ok(_), Error(Nil) ->
      list.key_find(query, "error")
      |> result.unwrap("")
      |> people.returned_error
      |> Error
    _, _, _ -> Error(people.AttemptRefused)
  }
}

pub fn forget(response: Response, request: Request) -> Response {
  cookies.put(response, request, True, name, "", 0)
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
