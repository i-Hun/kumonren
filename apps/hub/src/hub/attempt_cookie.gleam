//// An attempt at the provider: the browser leaves with it in a signed cookie and
//// comes back to the callback. Only the cookie says what it went for.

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

pub type Errand {
  ForSession
  /// A silent grant continues a sign-in. Consent returns to the settings.
  ForGrant(silent: Bool)
}

/// Sends the browser to the provider with a new attempt.
pub fn lead_away(
  request: Request,
  errand: Errand,
  address_of: fn(people.Attempt) -> Result(String, people.Refusal),
) -> Result(Response, people.Refusal) {
  let attempt = people.new_attempt()
  use address <- result.map(address_of(attempt))
  let mark = case errand {
    ForSession -> "app:"
    ForGrant(silent: True) -> "grant:app:"
    ForGrant(silent: False) -> "grant:away:"
  }
  let seconds = people.attempt_seconds
  let value = stamp(mark <> people.attempt_to_text(attempt), seconds)
  wisp.redirect(address)
  |> cookies.put(request, True, name, value, seconds)
}

/// What this browser left with. An absent or invalid attempt gives no session.
pub fn kept(request: Request, ctx: Context) -> Result(#(Errand, String), Nil) {
  use value <- result.try(
    cookies.signed(request, ctx, name) |> result.try(unstamp),
  )
  case value {
    "app:" <> rest -> Ok(#(ForSession, rest))
    "grant:app:" <> rest -> Ok(#(ForGrant(silent: True), rest))
    "grant:away:" <> rest -> Ok(#(ForGrant(silent: False), rest))
    _ -> Error(Nil)
  }
}

/// The attempt of this browser, the state and the code, or why there is no code.
pub fn returned(
  request: Request,
  attempt: String,
) -> Result(#(people.Attempt, String, String), people.Refusal) {
  let query = wisp.get_query(request)
  case
    people.attempt_from_text(attempt),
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
