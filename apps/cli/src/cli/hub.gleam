//// Requests to the hub, as a program with a token or as a signed-in session.

import cli/api.{type Operation}
import cli/exit
import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/result
import gleam/string

/// How the hub knows who asks.
pub type Auth {
  /// The token of the local user, or a key for programs.
  Bearer(token: String)
  /// The code of a sign-in in the browser, with the form key of that session.
  Session(cookie: String, form_key: String)
  Nobody
}

pub type Hub {
  Hub(url: String, auth: Auth)
}

/// Why there is no result.
pub type Failure {
  /// The answer names a code of the API.
  Denied(status: Int, code: String)
  SignedOut
  Unanswered(ffi.HttpFailure)
  Unreadable(what: String)
}

const timeout_ms = 60_000

/// The body of a request that the hub answered with a status of success.
pub fn call(
  hub: Hub,
  operation: Operation,
  body: String,
  more: List(#(String, String)),
) -> Result(String, Failure) {
  call_trusting(hub, operation, body, more, ffi.trust.system)
}

pub fn call_trusting(
  hub: Hub,
  operation: Operation,
  body: String,
  more: List(#(String, String)),
  trust: ffi.Authorities,
) -> Result(String, Failure) {
  use #(status, text) <- result.try(request(
    hub,
    operation,
    body,
    more,
    timeout_ms,
    trust,
  ))
  case status {
    200 | 202 | 204 -> Ok(text)
    _ -> Error(refusal(status, text))
  }
}

/// The status and the body of the answer, whatever the status is.
pub fn answer(
  hub: Hub,
  operation: Operation,
  body: String,
  more: List(#(String, String)),
  timeout_ms: Int,
) -> Result(#(Int, String), Failure) {
  request(hub, operation, body, more, timeout_ms, ffi.trust.system)
}

fn request(
  hub: Hub,
  operation: Operation,
  body: String,
  more: List(#(String, String)),
  timeout_ms: Int,
  trust: ffi.Authorities,
) -> Result(#(Int, String), Failure) {
  let url = hub.url <> api.path(operation)
  let headers = list_append(headers(hub.auth), more)
  let method = case api.method(operation) {
    api.Get -> ffi.HttpGet
    api.Delete -> ffi.HttpDelete
    api.Put -> ffi.HttpPut("application/json", <<body:utf8>>)
    api.Post -> ffi.HttpPost("application/json", <<body:utf8>>)
  }
  let reply = ffi.http_trusting(trust, method, url, headers, timeout_ms)
  case reply {
    Error(failure) -> Error(Unanswered(failure))
    Ok(#(status, _, bytes)) ->
      Ok(#(status, bit_array.to_string(bytes) |> result.unwrap("")))
  }
}

/// What a status that is no success means.
pub fn refusal(status: Int, body: String) -> Failure {
  case status, code(body) {
    // A good key on a route that is for people is also 401.
    401, "not_for_keys" as code -> Denied(status, code)
    401, _ -> SignedOut
    _, code -> Denied(status, code)
  }
}

pub fn headers(auth: Auth) -> List(#(String, String)) {
  case auth {
    Bearer(token) -> [#("authorization", "Bearer " <> token)]
    Session(cookie, form_key) -> [
      #("cookie", "__Host-kumonren=" <> cookie),
      #("x-form-key", form_key),
    ]
    Nobody -> []
  }
}

fn list_append(
  first: List(#(String, String)),
  second: List(#(String, String)),
) -> List(#(String, String)) {
  case first {
    [] -> second
    [header, ..rest] -> [header, ..list_append(rest, second)]
  }
}

fn code(body: String) -> String {
  json.parse(body, decode.at(["error"], decode.string))
  |> result.unwrap("unknown")
}

pub fn read(
  body: String,
  decoder: Decoder(value),
  what: String,
) -> Result(value, Failure) {
  json.parse(body, decoder) |> result.replace_error(Unreadable(what))
}

/// The hub knows nothing under this name yet.
pub fn is_missing(failure: Failure) -> Bool {
  case failure {
    Denied(status, _) -> status == 404
    SignedOut | Unanswered(_) | Unreadable(_) -> False
  }
}

/// Whether the same request may succeed a moment later.
pub fn is_passing(failure: Failure) -> Bool {
  case failure {
    Denied(status, _) -> status == 429 || status == 503
    Unanswered(_) -> True
    SignedOut | Unreadable(_) -> False
  }
}

pub fn exit_code(failure: Failure) -> exit.Code {
  case failure {
    Denied(..) | Unreadable(..) -> exit.Refused
    SignedOut -> exit.NotSignedIn
    Unanswered(..) -> exit.NoAnswer
  }
}

pub fn describe(failure: Failure) -> String {
  case failure {
    Denied(status, "not_for_keys" as code) ->
      refused(status, code)
      <> ". A key for programs cannot do this: sign in with `kumonren login`."
    Denied(status, code) -> refused(status, code)
    SignedOut ->
      "Not signed in, or the sign-in is over. Run `kumonren login URL`."
    Unanswered(failure) ->
      "No answer from the hub (" <> string.inspect(failure) <> ")."
    Unreadable(what) -> "The hub answered in an unknown way: " <> what <> "."
  }
}

fn refused(status: Int, code: String) -> String {
  "The hub refused: " <> code <> " (" <> string.inspect(status) <> ")"
}
