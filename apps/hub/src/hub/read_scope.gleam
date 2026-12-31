//// Whose data an answer holds, told by the handler that served it, because the
//// address does not always name the team. `hub/read_record` takes the word off
//// again and writes it into the action log.

import gleam/http/response
import gleam/list
import gleam/option.{type Option}
import wisp.{type Response}

const header = "x-read-scope"

/// `scope` is a team as `team/<name>`, or another scope that the hub has
/// checked.
pub fn of(answer: Response, scope: String) -> Response {
  response.set_header(answer, header, scope)
}

/// The scope, and the answer as it leaves the hub.
pub fn take(answer: Response) -> #(Option(String), Response) {
  let scope = response.get_header(answer, header) |> option.from_result
  let headers = list.filter(answer.headers, fn(one) { one.0 != header })
  #(scope, response.Response(..answer, headers:))
}
