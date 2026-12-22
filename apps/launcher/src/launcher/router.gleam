//// HTTP surface of the launcher. Everything but a command may be repeated.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Post, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/result
import identity
import sandbox.{type Output, type Refusal, type State}
import wisp.{type Request, type Response}

pub type Context {
  Context(
    start: fn(String) -> Result(Nil, Refusal),
    stop: fn(String) -> Result(Nil, Refusal),
    remove: fn(String) -> Result(Nil, Refusal),
    state: fn(String) -> Result(State, Refusal),
    run: fn(String, String, Int) -> Result(Output, Refusal),
    token: String,
  )
}

const body_limit = 1_000_000

pub fn handle(request: Request, context: Context) -> Response {
  use <- wisp.log_request(request)
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, body_limit)
  case wisp.path_segments(request) {
    ["readyz"] -> ready(context)
    ["v1", "sandboxes", name, ..rest] -> {
      use <- require_access(request, context.token, name)
      case request.method, rest {
        Get, [] -> state(context, name)
        Put, [] -> done(context.start(name))
        Delete, [] -> done(context.remove(name))
        Post, ["stop"] -> done(context.stop(name))
        Post, ["commands"] -> run(request, context, name)
        _, [] -> wisp.method_not_allowed([Get, Put, Delete])
        _, _ -> wisp.not_found()
      }
    }
    _ -> wisp.not_found()
  }
}

/// The token of the launcher opens everything. The key of a sandbox opens that
/// one alone, and cannot remove it: its disk belongs to the agent, not to one
/// turn.
fn require_access(
  request: Request,
  token: String,
  name: String,
  next: fn() -> Response,
) -> Response {
  let key = identity.sandbox_key(secret: token, name:)
  let allowed =
    carries(request, token)
    || { request.method != Delete && carries(request, key) }
  use <- bool.lazy_guard(!allowed, fn() { problem("unauthorized", 401) })
  next()
}

fn carries(request: Request, token: String) -> Bool {
  let given = request.get_header(request, "authorization") |> result.unwrap("")
  crypto.secure_compare(
    bit_array.from_string(given),
    bit_array.from_string("Bearer " <> token),
  )
}

/// Ready means that whoever runs the sandboxes answers, for any name.
fn ready(context: Context) -> Response {
  case context.state("ready") {
    Ok(_) -> wisp.ok()
    Error(refusal) -> refuse(refusal)
  }
}

fn state(context: Context, name: String) -> Response {
  case context.state(name) {
    Ok(state) -> answer(200, [#("state", json.string(state_name(state)))])
    Error(refusal) -> refuse(refusal)
  }
}

fn state_name(state: State) -> String {
  case state {
    sandbox.Absent -> "absent"
    sandbox.Running -> "running"
    sandbox.Changing -> "changing"
    sandbox.Stopped -> "stopped"
    sandbox.Broken -> "broken"
  }
}

fn run(request: Request, context: Context, name: String) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use command <- decode.field("command", decode.string)
    use seconds <- decode.field("timeout_seconds", decode.int)
    decode.success(#(command, seconds))
  }
  case decode.run(body, decoder) {
    Error(_) -> problem("invalid_body", 422)
    Ok(#(command, seconds)) ->
      case context.run(name, command, seconds) {
        Ok(output) ->
          answer(200, [
            #("exit_code", json.int(output.exit_code)),
            #("timed_out", json.bool(output.timed_out)),
            #("cut", json.bool(output.cut)),
            #("output", json.string(output.text)),
          ])
        Error(refusal) -> refuse(refusal)
      }
  }
}

fn done(outcome: Result(Nil, Refusal)) -> Response {
  case outcome {
    Ok(Nil) -> wisp.no_content()
    Error(refusal) -> refuse(refusal)
  }
}

fn refuse(refusal: Refusal) -> Response {
  case refusal {
    sandbox.InvalidName -> problem("invalid_name", 422)
    sandbox.InvalidCommand -> problem("invalid_command", 422)
    sandbox.NotRunning -> problem("not_running", 409)
    sandbox.NotReady -> problem("not_ready", 503)
    sandbox.Unavailable(detail:) -> {
      wisp.log_warning(detail)
      problem("outcome_unknown", 503)
    }
    sandbox.Failed(detail:) -> {
      wisp.log_error(detail)
      problem("internal", 500)
    }
  }
}

fn problem(code: String, status: Int) -> Response {
  answer(status, [#("error", json.string(code))])
}

fn answer(status: Int, fields: List(#(String, Json))) -> Response {
  json.object(fields) |> json.to_string |> wisp.json_response(status)
}
