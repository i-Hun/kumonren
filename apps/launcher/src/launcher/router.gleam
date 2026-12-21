//// HTTP surface of the launcher. Every operation may be repeated.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/result
import sandbox.{type Refusal, type Started, type State}
import wisp.{type Request, type Response}

pub type Context {
  Context(
    start: fn(String, Bool) -> Result(Started, Refusal),
    stop: fn(String) -> Result(Nil, Refusal),
    state: fn(String) -> Result(State, Refusal),
    token: String,
  )
}

pub fn handle(request: Request, context: Context) -> Response {
  use <- wisp.log_request(request)
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, 10_000)
  case wisp.path_segments(request) {
    ["healthz"] -> wisp.ok()
    ["v1", "sandboxes", name] -> {
      use <- require_token(request, context.token)
      case request.method {
        Put -> start(request, context, name)
        Get -> state(context, name)
        Delete -> stop(context, name)
        _ -> wisp.method_not_allowed([Get, Put, Delete])
      }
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

fn start(request: Request, context: Context, name: String) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["keeps_work"], decode.bool)) {
    Error(_) -> problem("invalid_body", 422)
    Ok(keeps_work) ->
      case context.start(name, keeps_work) {
        Ok(started) ->
          answer(200, [
            #("address", json.string(started.address)),
            #("token", json.string(started.token)),
          ])
        Error(refusal) -> refuse(refusal)
      }
  }
}

fn stop(context: Context, name: String) -> Response {
  case context.stop(name) {
    Ok(Nil) -> wisp.no_content()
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
    sandbox.Running -> "running"
    sandbox.Starting -> "starting"
    sandbox.Absent -> "absent"
  }
}

fn refuse(refusal: Refusal) -> Response {
  case refusal {
    sandbox.InvalidName -> problem("invalid_name", 422)
    sandbox.TryAgain -> problem("try_again", 503)
    sandbox.NotReady -> problem("not_ready", 503)
    sandbox.ImageMissing -> {
      wisp.log_error("the sandbox image is not on this computer")
      problem("image_missing", 500)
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
