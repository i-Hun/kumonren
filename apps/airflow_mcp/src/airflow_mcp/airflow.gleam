//// The API of Airflow, asked with the session of a person.

import airflow_mcp/session.{type Cookies}
import ffi
import gleam/bit_array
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
  fn(ffi.HttpMethod, String, List(#(String, String)), Int) ->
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

pub fn ask(
  site: Site,
  send: Send,
  cookies: Cookies,
  ask: Ask,
  accept: String,
) -> Result(#(Cookies, String), Failure) {
  let json = fn(body) { <<json.to_string(body):utf8>> }
  let method = case ask.method {
    Get -> ffi.HttpGet
    Post(body) -> ffi.HttpPost("application/json", json(body))
    Patch(body) -> ffi.HttpPatch("application/json", json(body))
  }
  let headers = [
    #("accept", accept),
    #("connection", "close"),
    session.header(cookies),
  ]
  case send(method, address(site, ask), headers, timeout_ms) {
    Error(_) -> Error(Silent)
    Ok(#(status, headers, body)) -> {
      let text = bit_array.to_string(body) |> result.unwrap("")
      case status {
        _ if status >= 200 && status < 300 ->
          Ok(#(session.renewed(cookies, headers), text))
        401 -> Error(NotSignedIn)
        _ if status >= 500 -> Error(Silent)
        _ -> Error(Refused(status:, text:))
      }
    }
  }
}

/// Whether Airflow knows the session, with the cookies that it has now. Airflow 2
/// says 403 both to somebody whom it does not know and to a person without a role.
pub fn check(
  site: Site,
  send: Send,
  cookies: Cookies,
) -> Result(Cookies, Failure) {
  case cookies {
    [] -> Error(NotSignedIn)
    _ ->
      Ask(Get, ["dags"], [#("limit", "1")])
      |> ask(site, send, cookies, _, "application/json")
      |> result.map(fn(answer) { answer.0 })
      |> result.map_error(fn(failure) {
        case failure {
          Refused(status: 403, ..) -> NotSignedIn
          Refused(..) | NotSignedIn | Silent -> failure
        }
      })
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
