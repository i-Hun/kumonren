//// HTTP surface of the runner: one command at a time comes in, its output goes
//// back in the answer.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/http
import gleam/http/request
import gleam/json
import gleam/result
import runner/command.{type Command, type Output}
import runner/shell.{type Broken}
import wisp.{type Request, type Response}

pub type Context {
  Context(run: fn(Command) -> Result(Output, Broken), token: String)
}

pub fn handle(request: Request, context: Context) -> Response {
  use <- wisp.log_request(request)
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, 1_000_000)
  case wisp.path_segments(request) {
    ["healthz"] -> wisp.ok()
    ["v1", "commands"] -> {
      use <- require_token(request, context.token)
      use <- wisp.require_method(request, http.Post)
      run(request, context)
    }
    _ -> wisp.not_found()
  }
}

fn require_token(
  request: Request,
  token: String,
  next: fn() -> Response,
) -> Response {
  let given = request.get_header(request, "authorization") |> result.unwrap("")
  let matches =
    crypto.secure_compare(
      bit_array.from_string(given),
      bit_array.from_string("Bearer " <> token),
    )
  use <- bool.lazy_guard(!matches, fn() { problem("unauthorized", 401) })
  next()
}

fn run(request: Request, context: Context) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, input()) {
    Error(_) -> problem("invalid_body", 422)
    Ok(#(text, seconds)) ->
      case command.new(text:, seconds:) {
        Error(invalid) -> problem(code(invalid), 422)
        Ok(command) ->
          case context.run(command) {
            Ok(output) -> wisp.json_response(encode(output), 200)
            Error(shell.Broken(detail:)) -> {
              wisp.log_error("run-command: " <> detail)
              problem("outcome_unknown", 500)
            }
          }
      }
  }
}

fn input() -> Decoder(#(String, Int)) {
  use text <- decode.field("command", decode.string)
  use seconds <- decode.field("timeout_seconds", decode.int)
  decode.success(#(text, seconds))
}

fn encode(output: Output) -> String {
  json.object([
    #("exit_code", json.int(output.exit_code)),
    #("timed_out", json.bool(output.timed_out)),
    #("cut", json.bool(output.cut)),
    #("output", json.string(output.text)),
  ])
  |> json.to_string
}

fn code(invalid: command.Invalid) -> String {
  case invalid {
    command.EmptyCommand -> "empty_command"
    command.CommandTooLong -> "command_too_long"
    command.NullCharacter -> "null_character"
    command.InvalidTimeout -> "invalid_timeout"
  }
}

fn problem(code: String, status: Int) -> Response {
  json.object([#("error", json.string(code))])
  |> json.to_string
  |> wisp.json_response(status)
}
