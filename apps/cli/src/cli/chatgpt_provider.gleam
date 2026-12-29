//// How `kumonren chatgpt` talks to the provider: the requests to it, and the
//// one request that the browser brings back.

import ffi
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/uri
import mist

const http_ms = 30_000

/// Why the provider gave nothing.
pub type NoReply {
  /// It refused: what was sent will not be accepted again.
  Ended(code: String)
  Silent
}

pub type NoCallback {
  PortTaken
  /// The person did not come back from the browser in time.
  NotCalled
}

/// Listens on the loopback address, then lets the person go to the provider,
/// and gives the query of the first callback that carries `state`. Any web page
/// can call this address, so another one does not end the attempt.
pub fn callback(
  port: Int,
  state: String,
  within_ms within_ms: Int,
  then then: fn() -> Nil,
) -> Result(String, NoCallback) {
  let queries = process.new_subject()
  use stop <- result.try(
    listen(port, fn(asked) {
      let query = option.unwrap(asked.query, "")
      let ours =
        uri.parse_query(query)
        |> result.try(list.key_find(_, "state"))
        == Ok(state)
      let status = case request.path_segments(asked), ours {
        ["auth", "callback"], True -> {
          process.send(queries, query)
          200
        }
        _, _ -> 404
      }
      response.new(status)
      |> response.set_body(
        mist.Bytes(bytes_tree.from_string(
          "You can close this window and go back to the terminal.",
        )),
      )
    }),
  )
  then()
  let query =
    process.receive(queries, within: within_ms)
    |> result.replace_error(NotCalled)
  // The answer reaches the browser before the server stops.
  process.sleep(200)
  stop()
  query
}

/// Serves on the loopback port until the returned function is called. A server
/// that cannot start ends the process that starts it, so another one does.
fn listen(
  port: Int,
  handler: fn(request.Request(mist.Connection)) ->
    response.Response(mist.ResponseData),
) -> Result(fn() -> Nil, NoCallback) {
  let ready = process.new_subject()
  let owner =
    process.spawn_unlinked(fn() {
      let stop = process.new_subject()
      let server =
        mist.new(handler)
        |> mist.bind("127.0.0.1")
        |> mist.port(port)
        |> mist.after_start(fn(_, _, _) { Nil })
        |> mist.start
      case server {
        Ok(started) -> {
          process.send(ready, Ok(#(stop, started.pid)))
          // Its end, which is a normal one, ends the server.
          process.receive_forever(stop)
        }
        Error(_) -> process.send(ready, Error(PortTaken))
      }
    })
  let monitor = process.monitor(owner)
  let answer =
    process.new_selector()
    |> process.select(ready)
    |> process.select_specific_monitor(monitor, fn(_) { Error(PortTaken) })
    |> process.selector_receive_forever
  process.demonitor_process(monitor)
  use #(stop, server) <- result.map(answer)
  fn() {
    let ended = process.monitor(server)
    process.send(stop, Nil)
    process.new_selector()
    |> process.select_specific_monitor(ended, fn(_) { Nil })
    |> process.selector_receive_forever
  }
}

pub fn post(url: String, form: String) -> Result(String, NoReply) {
  ffi.http_post(
    url:,
    headers: [#("accept", "application/json")],
    content_type: "application/x-www-form-urlencoded",
    body: bit_array.from_string(form),
    timeout_ms: http_ms,
  )
  |> read
}

pub fn get(url: String) -> Result(String, NoReply) {
  ffi.http_request(ffi.HttpGet, url:, headers: [], timeout_ms: http_ms)
  |> read
}

/// Only 400 and 401 refuse for good, as OAuth answers; a 403 or 404 may come
/// from a proxy on the way. The body is not repeated: it may hold tokens.
fn read(
  reply: Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(String, NoReply) {
  case reply {
    Ok(#(200, _, body)) ->
      bit_array.to_string(body) |> result.replace_error(Silent)
    Ok(#(status, _, body)) if status == 400 || status == 401 -> {
      let text = bit_array.to_string(body) |> result.unwrap("")
      Error(Ended(code_of(text, status)))
    }
    _ -> Error(Silent)
  }
}

fn code_of(body: String, status: Int) -> String {
  [
    "invalid_grant", "invalid_refresh_token", "token_expired",
    "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused",
    "invalid_client",
  ]
  |> list.find(fn(code) { string.contains(body, "\"" <> code <> "\"") })
  |> result.unwrap(int.to_string(status))
}
