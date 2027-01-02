//// HTTP surface of the launcher. Everything but commands may be repeated.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Post, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/option.{type Option}
import gleam/result
import identity
import launcher/action.{type Action}
import launcher/gate_rules.{type Door}
import launcher/keyed_get.{type Outcome, type Review, type Scope}
import launcher/operation.{
  type Access, type Allowance, type Operation, type Post,
}
import sandbox.{type Output, type Refusal, type State}
import wisp.{type Request, type Response}

/// The operations of the driver by the name of a sandbox. `token` is that of
/// the hub.
pub type Context {
  Context(
    start: fn(String, Allowance) -> Result(Nil, Refusal),
    stop: fn(String) -> Result(Nil, Refusal),
    remove: fn(String) -> Result(Nil, Refusal),
    state: fn(String) -> Result(State, Refusal),
    /// How a sandbox runs or ended, in words and numbers that are safe to show.
    diagnose: fn(String) -> Result(Json, Refusal),
    run: fn(String, String, Int, Allowance, Review) -> Result(Outcome, Refusal),
    resume: fn(String, Allowance, Scope) -> Result(Outcome, Refusal),
    look: fn(String, String, Int) -> Result(Output, Refusal),
    /// Whether whoever runs the sandboxes answers, for the probes.
    ready: fn() -> Result(Nil, Refusal),
    /// Runs the work. A launcher that stops waits for it.
    counted: fn(fn() -> Nil) -> Nil,
    token: String,
    hub_url: String,
    /// For a gate that runs apart.
    gate: Option(Door),
  )
}

const body_limit = 1_000_000

/// Every route but `readyz` needs a token. Only the hub may delete a sandbox
/// or look at a background process outside a turn. The gate has its own routes.
pub fn handle(request: Request, context: Context) -> Response {
  handle_with(request, context, ffi.http_post)
}

pub fn handle_with(request: Request, context: Context, send: Post) -> Response {
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, body_limit)
  case wisp.path_segments(request) {
    // Several for each connection of a sandbox, so they are not in the log.
    ["v1", "gate", ..route] -> gate_rules.answer(request, route, context.gate)
    segments -> {
      use <- wisp.log_request(request)
      routed(request, segments, context, send)
    }
  }
}

fn routed(
  request: Request,
  segments: List(String),
  context: Context,
  send: Post,
) -> Response {
  case segments {
    ["readyz"] -> ready(context)
    ["v1", "sandboxes", name, ..rest] -> {
      use access <- require_access(request, context, name, send)
      let done = fn(_) { wisp.no_content() }
      case request.method, rest {
        Get, [] -> {
          use state <- execute(context, access, action.State, fn(_, _) {
            context.state(name)
          })
          answer(200, [#("state", json.string(state_name(state)))])
        }
        Put, [] -> {
          use hosts <- with_hosts(request)
          // A named list can only take hosts away from what is allowed.
          let start = fn(allowed: Allowance, _) {
            let hosts = sandbox.both(allowed.hosts, hosts)
            context.start(name, operation.Allowance(..allowed, hosts:))
          }
          execute(context, access, action.Start, start, done)
        }
        Delete, [] ->
          case context.remove(name) {
            Ok(Nil) -> wisp.no_content()
            Error(refusal) -> refuse(refusal)
          }
        Post, ["stop"] ->
          execute(
            context,
            access,
            action.Stop,
            fn(_, _) { context.stop(name) },
            done,
          )
        Post, ["commands"] -> {
          use command, seconds, body <- with_command(request)
          use command <- with_foreground(command, body)
          let run = fn(allowed, admission) {
            use text, review <- keyed_get.command(admission, command, allowed)
            context.run(name, text, seconds, allowed, review)
          }
          execute(context, access, action.Command, run, command_response)
        }
        Post, ["keyed-resume"] ->
          case access {
            operation.Administrator -> problem("unauthorized", 401)
            operation.Turn(..) -> {
              use call_id <- with_call_id(request)
              let resume = fn(allowed, admission) {
                use scope <- keyed_get.resume(admission, call_id, allowed)
                context.resume(name, allowed, scope)
              }
              execute(context, access, action.Command, resume, command_response)
            }
          }
        Post, ["looks"] ->
          case access {
            operation.Turn(..) -> problem("unauthorized", 401)
            operation.Administrator -> {
              use command, seconds, _ <- with_command(request)
              case context.look(name, command, seconds) {
                Ok(value) -> output(value)
                Error(refusal) -> refuse(refusal)
              }
            }
          }
        Get, ["diagnostics"] ->
          case access {
            operation.Turn(..) -> problem("unauthorized", 401)
            operation.Administrator ->
              case context.diagnose(name) {
                Ok(report) ->
                  report |> json.to_string |> wisp.json_response(200)
                Error(refusal) -> unseen(refusal)
              }
          }
        _, [] -> wisp.method_not_allowed([Get, Put, Delete])
        _, _ -> wisp.not_found()
      }
    }
    _ -> wisp.not_found()
  }
}

/// Administration is independent of turn admission. A turn needs both the
/// sandbox key and its own grant, and can never delete the agent's disk.
fn require_access(
  request: Request,
  context: Context,
  name: String,
  send: Post,
  next: fn(Access) -> Response,
) -> Response {
  case carries(request, context.token) {
    True -> next(operation.Administrator)
    False -> {
      let key = identity.sandbox_key(secret: context.token, name:)
      let id = request.get_header(request, "x-kumonren-turn-id")
      let proof = request.get_header(request, "x-kumonren-turn-token")
      case request.method != Delete && carries(request, key), id, proof {
        True, Ok(id), Ok(proof) if id != "" && proof != "" ->
          next(operation.Turn(
            context.hub_url,
            context.token,
            name,
            id,
            proof,
            send,
          ))
        _, _, _ -> problem("unauthorized", 401)
      }
    }
  }
}

fn carries(request: Request, token: String) -> Bool {
  let given = request.get_header(request, "authorization") |> result.unwrap("")
  crypto.secure_compare(
    bit_array.from_string(given),
    bit_array.from_string("Bearer " <> token),
  )
}

fn ready(context: Context) -> Response {
  case context.ready() {
    Ok(_) -> wisp.ok()
    Error(refusal) -> refuse(refusal)
  }
}

fn execute(
  context: Context,
  access: Access,
  action: Action,
  driver: fn(Allowance, Option(Operation)) -> Result(a, Refusal),
  success: fn(a) -> Response,
) -> Response {
  case operation.run(access, action, context.counted, context.state, driver) {
    Ok(value) -> success(value)
    Error(operation.Denied) -> problem("unauthorized", 401)
    Error(operation.Unavailable) -> problem("outcome_unknown", 503)
    Error(operation.Driver(refusal)) -> refuse(refusal)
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

fn with_command(
  request: Request,
  next: fn(String, Int, decode.Dynamic) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use command <- decode.field("command", decode.string)
    use seconds <- decode.field("timeout_seconds", decode.int)
    decode.success(#(command, seconds))
  }
  case decode.run(body, decoder) {
    Error(_) -> problem("invalid_body", 422)
    Ok(#(command, seconds)) -> next(command, seconds, body)
  }
}

fn with_foreground(
  command: String,
  body: decode.Dynamic,
  next: fn(keyed_get.Command) -> Response,
) -> Response {
  case command {
    "kumonren-get " <> text -> {
      let decoder =
        decode.optional_field(
          "call_id",
          option.None,
          decode.map(decode.string, option.Some),
          decode.success,
        )
      case decode.run(body, decoder) {
        Error(_) | Ok(option.Some("")) -> problem("invalid_body", 422)
        Ok(call_id) -> next(keyed_get.Keyed(text, call_id))
      }
    }
    _ -> next(keyed_get.Plain(command))
  }
}

fn with_call_id(request: Request, next: fn(String) -> Response) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["call_id"], decode.string)) {
    Error(_) | Ok("") -> problem("invalid_body", 422)
    Ok(call_id) -> next(call_id)
  }
}

/// The hosts that a start names in its body. Without a body it names none.
fn with_hosts(
  request: Request,
  next: fn(Option(List(String))) -> Response,
) -> Response {
  use body <- wisp.require_bit_array_body(request)
  let decoder = decode.at(["hosts"], decode.list(decode.string))
  case body {
    <<>> -> next(option.None)
    _ ->
      case json.parse_bits(body, decoder) {
        Ok(hosts) -> next(option.Some(hosts))
        Error(_) -> problem("invalid_body", 422)
      }
  }
}

fn command_response(outcome: Outcome) -> Response {
  case outcome {
    keyed_get.Answered(value) -> output(value)
    keyed_get.Pending -> wisp.response(202)
  }
}

fn output(value: Output) -> Response {
  answer(200, [
    #("exit_code", json.int(value.exit_code)),
    #("timed_out", json.bool(value.ending == sandbox.TimedOut)),
    #("cut", json.bool(value.extent == sandbox.Cut)),
    #("output", json.string(value.text)),
  ])
}

fn refuse(refusal: Refusal) -> Response {
  case refusal {
    sandbox.InvalidName -> problem("invalid_name", 422)
    sandbox.InvalidCommand -> problem("invalid_command", 422)
    sandbox.NotRunning -> problem("not_running", 409)
    sandbox.NotReady -> problem("not_ready", 503)
    sandbox.UnknownImage -> problem("unknown_image", 422)
    sandbox.UnknownSize -> problem("unknown_size", 422)
    sandbox.OtherImage -> problem("other_image", 422)
    sandbox.OtherSize -> problem("other_size", 422)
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

/// A look that failed. What runs the sandboxes may quote what a program chose,
/// so only the kind of the failure is answered and written to the log.
fn unseen(refusal: Refusal) -> Response {
  case refusal {
    sandbox.InvalidName -> problem("invalid_name", 422)
    sandbox.Unavailable(_) -> {
      wisp.log_warning("sandbox diagnostics: no answer")
      problem("outcome_unknown", 503)
    }
    sandbox.InvalidCommand
    | sandbox.NotRunning
    | sandbox.NotReady
    | sandbox.UnknownImage
    | sandbox.UnknownSize
    | sandbox.OtherImage
    | sandbox.OtherSize
    | sandbox.Failed(_) -> {
      wisp.log_error("sandbox diagnostics: the look was refused")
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
