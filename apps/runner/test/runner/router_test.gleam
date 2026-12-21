import gleam/http
import gleam/json
import runner/command.{Output}
import runner/router.{Context}
import runner/shell
import wisp/simulate

const token = "0123456789abcdef0123456789abcdef"

fn call(header: String, seconds: Int, outcome) -> #(Int, String) {
  let response =
    simulate.request(http.Post, "/v1/commands")
    |> simulate.header("authorization", header)
    |> simulate.json_body(
      json.object([
        #("command", json.string("ls")),
        #("timeout_seconds", json.int(seconds)),
      ]),
    )
    |> router.handle(Context(run: fn(_) { outcome }, token:))
  #(response.status, simulate.read_body(response))
}

const listing = Output(text: "a\n", exit_code: 0, timed_out: False, cut: False)

pub fn result_is_returned_test() {
  assert call("Bearer " <> token, 5, Ok(listing))
    == #(
      200,
      "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"a\\n\"}",
    )
}

pub fn another_sandbox_cannot_run_commands_test() {
  assert call("Bearer other", 5, Ok(listing))
    == #(401, "{\"error\":\"unauthorized\"}")
}

pub fn wrong_timeout_is_refused_test() {
  assert call("Bearer " <> token, 0, Ok(listing))
    == #(422, "{\"error\":\"invalid_timeout\"}")
}

pub fn broken_script_does_not_look_like_a_result_test() {
  assert call("Bearer " <> token, 5, Error(shell.Broken("x")))
    == #(500, "{\"error\":\"outcome_unknown\"}")
}
