import gleam/http
import gleam/http/response
import gleam/json
import gleam/list
import hub/router
import hub/support
import identity
import sessions
import wisp.{type Request, type Response}
import wisp/simulate

const token = "test-only-test-only-test-only-00"

/// Also checks that the router passes each value in its own place.
fn call(
  request: Request,
  answer: Result(sessions.Receipt, sessions.Refusal),
) -> Response {
  let accept_message = fn(session_id, request_key, text, _) {
    assert #(session_id, request_key, text) == #("s-1", "r-1", "Hello")
    answer
  }
  router.handle(request, support.without_database(token, accept_message))
}

fn message() -> Request {
  simulate.request(http.Post, "/api/v1/sessions/s-1/messages")
  |> simulate.header("authorization", "Bearer " <> token)
  |> simulate.header("idempotency-key", "r-1")
  |> simulate.json_body(json.object([#("text", json.string("Hello"))]))
}

fn seen(response: Response) -> #(Int, String) {
  #(response.status, simulate.read_body(response))
}

pub fn accepted_message_returns_its_number_test() -> Nil {
  assert seen(call(message(), Ok(sessions.Accepted(3))))
    == #(202, "{\"sequence\":3,\"replayed\":false}")
}

pub fn repeated_request_says_so_test() -> Nil {
  assert seen(call(message(), Ok(sessions.Replayed(3))))
    == #(202, "{\"sequence\":3,\"replayed\":true}")
}

pub fn wrong_token_is_refused_test() -> Nil {
  let request = message() |> simulate.header("authorization", "Bearer wrong")
  assert seen(call(request, Ok(sessions.Accepted(3))))
    == #(401, "{\"error\":\"unauthorized\"}")
}

pub fn each_refusal_has_its_status_and_code_test() -> Nil {
  use #(refusal, status, code) <- list.each([
    #(sessions.InvalidSessionId, 422, "invalid_session_id"),
    #(sessions.InvalidRequestKey, 422, "invalid_idempotency_key"),
    #(sessions.EmptyText, 422, "empty_text"),
    #(sessions.NullCharacter, 422, "null_character"),
    #(sessions.TextTooLong(limit: 1), 422, "text_too_long"),
    #(sessions.RequestKeyReused, 409, "idempotency_key_reused"),
    #(sessions.TryAgain, 503, "try_again"),
    // The caller must not see the detail of a defect.
    #(sessions.StoreDefect("relation is missing"), 500, "internal"),
  ])
  assert seen(call(message(), Error(refusal)))
    == #(status, "{\"error\":\"" <> code <> "\"}")
}

pub fn only_supported_interface_languages_are_accepted_test() -> Nil {
  use fields <- list.each([
    [],
    [#("language", json.null())],
    [#("language", json.int(1))],
    [#("language", json.string("de"))],
    [#("language", json.string("EN"))],
    [#("language", json.string("en "))],
  ])
  let request =
    simulate.request(http.Put, "/api/v1/me/language")
    |> simulate.header("authorization", "Bearer " <> token)
    |> simulate.json_body(json.object(fields))
  assert seen(call(request, Ok(sessions.Accepted(3))))
    == #(422, "{\"error\":\"invalid_body\"}")
}

pub fn missing_request_key_reaches_the_module_as_empty_test() -> Nil {
  let request = message() |> simulate.header("idempotency-key", "")
  let accept_message = fn(_, request_key, _, _) {
    assert request_key == ""
    Error(sessions.InvalidRequestKey)
  }
  let context = support.without_database(token, accept_message)
  assert router.handle(request, context).status == 422
}

pub fn health_needs_no_token_test() -> Nil {
  let request = simulate.request(http.Get, "/healthz")
  assert call(request, Ok(sessions.Accepted(1))).status == 200
}

/// A gateway reads them without a token.
pub fn public_turn_keys_are_open_test() -> Nil {
  let context =
    support.without_database(token, fn(_, _, _, _) { Ok(sessions.Accepted(3)) })
  let path = "/.well-known/jwks.json"
  let response = router.handle(simulate.request(http.Get, path), context)
  assert response.get_header(response, "cache-control") == Ok("max-age=60")
  assert seen(response) == #(200, identity.public_keys(context.turn_key))
  let response = router.handle(simulate.request(http.Post, path), context)
  assert response.status == 405
}
