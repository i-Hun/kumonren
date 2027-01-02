//// Which engines and launchers the hub serves, by the number that they send.

import gleam/http
import gleam/list
import gleam/option.{None, Some}
import hub/context.{Context}
import hub/protocol
import hub/support
import wisp
import wisp/simulate

const too_new = #(503, "{\"error\":\"protocol_too_new\"}")

const too_old = #(503, "{\"error\":\"protocol_too_old\"}")

/// Every route of the engine and the launcher.
const paths = [
  "/internal/v1/turns/claim", "/internal/v1/turns/signals",
  "/internal/v1/turns/a/model-calls", "/internal/v1/turns/a/finish",
  "/internal/v1/sandbox-operations/admit",
]

pub fn a_number_that_the_hub_does_not_know_is_refused_everywhere_test() -> Nil {
  use database <- support.with_database
  let context =
    Context(..support.hub(database, None), launcher_token: Some("launcher"))
  use path <- list.each(paths)
  let send = fn(headers) {
    let request = simulate.request(http.Post, path)
    support.send(
      context,
      list.fold(headers, request, fn(request, number) {
        simulate.header(request, "x-kumonren-protocol", number)
      }),
    )
  }
  assert send(["2"]) == too_new
  assert send(["1.1"]) == too_new
  // Release 0.2.0 sends no number. Both get as far as the token.
  assert send([]).0 == 401
  assert send(["1"]).0 == 401
}

pub fn a_hub_that_gave_up_old_numbers_says_so_test() -> Nil {
  let send = fn(headers) {
    let request =
      list.fold(headers, simulate.request(http.Post, "/"), fn(request, number) {
        simulate.header(request, "x-kumonren-protocol", number)
      })
    let response =
      protocol.require_between(request, oldest: 1, newest: 2, next: fn() {
        wisp.ok()
      })
    #(response.status, simulate.read_body(response))
  }
  assert send([]) == too_old
  assert send(["0"]) == too_old
  assert send(["1"]) == #(200, "OK")
  assert send(["2"]) == #(200, "OK")
  assert send(["3"]) == too_new
}
