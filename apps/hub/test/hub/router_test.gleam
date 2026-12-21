import gleam/http
import gleam/json
import hub/router.{Context}
import sessions/domain
import sessions/ports.{MessageStore}
import wisp.{type Request, type Response}
import wisp/simulate

const token = "0123456789abcdef0123456789abcdef"

fn call(request: Request, stored: Result(domain.Stored, ports.StoreError)) {
  let store = MessageStore(append: fn(_) { stored })
  router.handle(request, Context(messages: store, access_token: token))
}

fn message(text: String) -> Request {
  simulate.request(http.Post, "/api/v1/sessions/s-1/messages")
  |> simulate.header("authorization", "Bearer " <> token)
  |> simulate.header("idempotency-key", "r-1")
  |> simulate.json_body(json.object([#("text", json.string(text))]))
}

fn seen(response: Response) -> #(Int, String) {
  #(response.status, simulate.read_body(response))
}

pub fn accepted_message_returns_its_number_test() {
  assert seen(call(message("Hello"), Ok(domain.Added(3))))
    == #(202, "{\"sequence\":3,\"replayed\":false}")
}

pub fn repeated_request_says_so_test() {
  let stored = domain.AlreadyThere(sequence: 3, text: "Hello")
  assert seen(call(message("Hello"), Ok(stored)))
    == #(202, "{\"sequence\":3,\"replayed\":true}")
}

pub fn wrong_token_is_refused_test() {
  let request =
    message("Hello") |> simulate.header("authorization", "Bearer wrong")
  assert seen(call(request, Ok(domain.Added(3))))
    == #(401, "{\"error\":\"unauthorized\"}")
}

pub fn missing_request_key_is_refused_test() {
  let request = message("Hello") |> simulate.header("idempotency-key", "")
  assert seen(call(request, Ok(domain.Added(3))))
    == #(422, "{\"error\":\"invalid_idempotency_key\"}")
}

pub fn defect_is_not_shown_to_the_caller_test() {
  let stored = Error(ports.StoreDefect("relation is missing"))
  assert seen(call(message("Hello"), stored))
    == #(500, "{\"error\":\"internal\"}")
}

pub fn health_needs_no_token_test() {
  let request = simulate.request(http.Get, "/healthz")
  assert call(request, Ok(domain.Added(1))).status == 200
}
