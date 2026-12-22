import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json
import launcher/router.{Context}
import sandbox.{type Refusal, Output}
import wisp/simulate

const token = "0123456789abcdef0123456789abcdef"

fn call_as(
  given: String,
  method: Method,
  path: String,
  outcome: Result(Nil, Refusal),
) -> #(Int, String) {
  let answer = fn(_) { outcome }
  let context =
    Context(
      start: answer,
      stop: answer,
      remove: answer,
      state: fn(_) { Ok(sandbox.Absent) },
      run: fn(name, command, seconds) {
        assert #(name, command, seconds) == #("a-1", "ls", 5)
        case outcome {
          Ok(Nil) -> Ok(Output("text", 1, False, True))
          Error(refusal) -> Error(refusal)
        }
      },
      token:,
    )
  let body =
    json.object([
      #("command", json.string("ls")),
      #("timeout_seconds", json.int(5)),
    ])
  let response =
    simulate.request(method, "/v1/sandboxes/a-1" <> path)
    |> simulate.header("authorization", "Bearer " <> given)
    |> simulate.json_body(body)
    |> router.handle(context)
  #(response.status, simulate.read_body(response))
}

fn call(method: Method, path: String) -> #(Int, String) {
  call_as(token, method, path, Ok(Nil))
}

pub fn every_operation_has_an_answer_test() {
  assert call(Put, "") == #(204, "")
  assert call(Get, "") == #(200, "{\"state\":\"absent\"}")
  assert call(Post, "/stop") == #(204, "")
  assert call(Delete, "") == #(204, "")
  assert call(Post, "/commands")
    == #(
      200,
      "{\"exit_code\":1,\"timed_out\":false,\"cut\":true,\"output\":\"text\"}",
    )
}

pub fn wrong_token_is_refused_test() {
  assert call_as("other", Post, "/commands", Ok(Nil))
    == #(401, "{\"error\":\"unauthorized\"}")
}

pub fn unknown_paths_are_refused_test() {
  assert call(Post, "").0 == 405
  assert call(Get, "/commands").0 == 404
  assert call(Post, "/commands/1").0 == 404
}

pub fn refusals_keep_details_inside_test() {
  assert call_as(token, Put, "", Error(sandbox.Failed("socket path")))
    == #(500, "{\"error\":\"internal\"}")
  assert call_as(token, Post, "/commands", Error(sandbox.NotRunning))
    == #(409, "{\"error\":\"not_running\"}")
  assert call_as(token, Post, "/commands", Error(sandbox.Unavailable("lost")))
    == #(503, "{\"error\":\"outcome_unknown\"}")
}
