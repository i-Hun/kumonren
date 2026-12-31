//// An attempt at the provider: the browser leaves with it in a signed cookie and
//// comes back to the callback. Only the cookie says what it went for.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/cookies
import people
import wisp.{type Request, type Response}

const name = "kumonren_attempt"

pub type Errand {
  ForSession
  /// A sign-in for a program in a terminal: no browser session, a code to copy.
  ForTerminal(verification: Option(String))
  /// A silent grant continues a sign-in. Consent returns to the settings.
  ForGrant(silent: Bool)
}

/// What a browser left with: for what, to which provider and the attempt.
pub type Kept {
  Kept(errand: Errand, at: String, attempt: String)
}

/// Sends the browser to the provider with a new attempt. `at` is the name of the
/// provider, empty for the one of the environment.
pub fn lead_away(
  request: Request,
  errand: Errand,
  at provider: String,
  to address_of: fn(people.Attempt) -> Result(String, people.Refusal),
) -> Result(Response, people.Refusal) {
  let attempt = people.new_attempt()
  use address <- result.map(address_of(attempt))
  let mark = case errand {
    ForSession -> "app:"
    ForTerminal(None) -> "terminal:"
    ForTerminal(Some(challenge)) -> "setup:" <> challenge <> ":"
    ForGrant(silent: True) -> "grant:app:"
    ForGrant(silent: False) -> "grant:away:"
  }
  let mark = case provider {
    "" -> mark
    _ -> "at:" <> provider <> ":" <> mark
  }
  let seconds = people.attempt_seconds
  let value = stamp(mark <> people.attempt_to_text(attempt), seconds)
  wisp.redirect(address)
  |> cookies.put(request, cookies.OfCompany, name, value, seconds)
}

/// What this browser left with. An absent or invalid attempt gives no session.
pub fn kept(request: Request, context: Context) -> Option(Kept) {
  use value <- option.then(
    cookies.signed(request, context, name) |> option.then(unstamp),
  )
  let #(at, value) = case value {
    "at:" <> rest -> string.split_once(rest, ":") |> result.unwrap(#("", ""))
    _ -> #("", value)
  }
  use #(errand, attempt) <- option.map(errand_of(value))
  Kept(errand:, at:, attempt:)
}

fn errand_of(value: String) -> Option(#(Errand, String)) {
  case value {
    "app:" <> rest -> Some(#(ForSession, rest))
    "terminal:" <> rest -> Some(#(ForTerminal(None), rest))
    "setup:" <> rest ->
      string.split_once(rest, ":")
      |> result.map(fn(pair) { #(ForTerminal(Some(pair.0)), pair.1) })
      |> option.from_result
    "grant:app:" <> rest -> Some(#(ForGrant(silent: True), rest))
    "grant:away:" <> rest -> Some(#(ForGrant(silent: False), rest))
    _ -> None
  }
}

/// The attempt of this browser, the state and the code, or why there is no code.
pub fn returned(
  request: Request,
  attempt: String,
) -> Result(#(people.Attempt, String, String), people.Refusal) {
  use attempt <- result.try(
    people.attempt_from_text(attempt)
    |> result.replace_error(people.AttemptRefused),
  )
  let query = wisp.get_query(request)
  case list.key_find(query, "state"), list.key_find(query, "code") {
    Ok(state), Ok(code) -> Ok(#(attempt, state, code))
    Ok(_), Error(Nil) ->
      list.key_find(query, "error")
      |> result.unwrap("")
      |> people.returned_error
      |> Error
    Error(Nil), _ -> Error(people.AttemptRefused)
  }
}

pub fn forget(response: Response, request: Request) -> Response {
  cookies.put(response, request, cookies.OfCompany, name, "", 0)
}

/// The end of a signed value is inside it: a browser may keep a cookie longer.
pub fn stamp(value: String, seconds: Int) -> String {
  int.to_string(now() + seconds) <> ":" <> value
}

/// `None` when the value is over, or was never stamped.
pub fn unstamp(text: String) -> Option(String) {
  let stamped = {
    use #(end, value) <- result.try(string.split_once(text, ":"))
    int.parse(end) |> result.map(fn(end) { #(end, value) })
  }
  let now = now()
  case stamped {
    Ok(#(end, value)) if end > now -> Some(value)
    Ok(_) | Error(Nil) -> None
  }
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}
