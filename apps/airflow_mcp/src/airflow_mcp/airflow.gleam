//// The API of Airflow, asked with the session of a person.

import airflow_mcp/session.{type Cookies}
import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string
import gleam/uri

pub type Version {
  Two
  Three
}

pub type Site {
  Site(version: Version, url: String)
}

pub type Send =
  fn(Method, String, List(#(String, String)), Int) ->
    Result(ffi.HttpReply, ffi.HttpFailure)

pub type Method {
  Get
  Post(Json)
  Patch(Json)
}

/// One request to the API. The parts of `path` are encoded here.
pub type Ask {
  Ask(method: Method, path: List(String), query: List(#(String, String)))
}

pub type Failure {
  /// Airflow does not know the session any more.
  NotSignedIn
  /// The person may not, or the request makes no sense. The text of Airflow.
  Refused(status: Int, text: String)
  /// Nobody knows what happened to the request.
  Silent
}

const timeout_ms = 30_000

pub const as_json = "application/json"

pub fn ask(
  site: Site,
  send: Send,
  cookies: Cookies,
  ask: Ask,
  accept: String,
) -> Result(#(Cookies, String), Failure) {
  // The client would go up one level for two dots.
  use <- bool.guard(
    list.any(ask.path, list.contains(["", ".", ".."], _)),
    Error(Refused(status: 404, text: "a name is empty or only dots")),
  )
  let headers = [
    #("accept", accept),
    #("connection", "close"),
    ..session.headers(cookies)
  ]
  case send(ask.method, address(site, ask), headers, timeout_ms) {
    Error(_) -> Error(Silent)
    Ok(#(status, headers, body)) -> {
      let text = bit_array.to_string(body) |> result.unwrap("")
      case status {
        _ if status >= 200 && status < 300 -> {
          // The page of a sign-in in front of Airflow is no answer.
          let is_whole =
            accept != as_json || result.is_ok(json.parse(text, decode.dynamic))
          case is_whole {
            True -> Ok(#(session.renewed(cookies, headers), text))
            False -> Error(Silent)
          }
        }
        401 -> Error(NotSignedIn)
        _ if status >= 500 -> Error(Silent)
        _ -> Error(Refused(status:, text:))
      }
    }
  }
}

/// The cookies that Airflow knows a person by.
pub type Known {
  Known(
    now: Cookies,
    /// What the next check needs. Without a `_token` that Airflow gives anew for
    /// the session: it would work for the rest of its day after a sign-out.
    later: Cookies,
  )
}

pub fn check(
  site: Site,
  send: Send,
  cookies: Cookies,
) -> Result(Known, Failure) {
  use <- bool.guard(cookies == [], Error(NotSignedIn))
  case site.version, session.gives_tokens(cookies) {
    Three, True -> {
      use set <- result.try(next_token(site, send, cookies))
      let new = session.renewed([], set)
      let gives_none = session.without_token(new) == new
      use now <- result.map(is_known(site, send, session.renewed(cookies, set)))
      case gives_none {
        True -> Known(now:, later: now)
        False -> Known(now:, later: session.without_token(now))
      }
    }
    Three, False | Two, True | Two, False ->
      is_known(site, send, cookies)
      |> result.map(fn(now) { Known(now:, later: now) })
  }
}

/// Airflow 2 says 403 both to somebody whom it does not know and to a person
/// without a role.
fn is_known(
  site: Site,
  send: Send,
  cookies: Cookies,
) -> Result(Cookies, Failure) {
  let asked =
    Ask(Get, ["dags"], [#("limit", "1")])
    |> ask(site, send, cookies, _, as_json)
  case asked {
    Ok(#(cookies, _)) -> Ok(cookies)
    Error(Refused(status: 403, ..)) | Error(NotSignedIn) -> Error(NotSignedIn)
    Error(Refused(status:, text:)) -> Error(Refused(status:, text:))
    Error(Silent) -> Error(Silent)
  }
}

/// In Airflow 3 `_token` lives for a day, and the pages of 3.0 take it out of the
/// browser. For the `session` beside it this page gives another, in the headers
/// of its answer. Where it gives none, the old one has to do.
fn next_token(
  site: Site,
  send: Send,
  cookies: Cookies,
) -> Result(List(#(String, String)), Failure) {
  let headers = [#("connection", "close"), ..session.headers(cookies)]
  case send(Get, site.url <> "/auth/", headers, timeout_ms) {
    Ok(#(status, headers, _)) if status < 500 -> Ok(headers)
    Ok(_) | Error(_) -> Error(Silent)
  }
}

/// `Send` over the network.
pub fn over_http(
  method: Method,
  url: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
) -> Result(ffi.HttpReply, ffi.HttpFailure) {
  let bytes = fn(body) { <<json.to_string(body):utf8>> }
  let request = ffi.http_request(_, url:, headers:, timeout_ms:)
  case method {
    Get -> request(ffi.HttpGet)
    Patch(body) -> request(ffi.HttpPatch(as_json, bytes(body)))
    Post(body) ->
      ffi.http_post(
        url:,
        headers:,
        content_type: as_json,
        body: bytes(body),
        timeout_ms:,
      )
  }
}

fn address(site: Site, ask: Ask) -> String {
  let api = case site.version {
    Two -> "/api/v1/"
    Three -> "/api/v2/"
  }
  let query = case ask.query {
    [] -> ""
    query -> "?" <> uri.query_to_string(query)
  }
  let path = list.map(ask.path, uri.percent_encode) |> string.join("/")
  site.url <> api <> path <> query
}
