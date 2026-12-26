//// Scoped access is one durable admission per driver call. Only the worker
//// making that call can report its end, even if the engine disconnects.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox.{type Refusal}
import wisp

/// Who asks. A turn has to be admitted by the hub for every operation, an
/// administrator does not.
pub type Access {
  Administrator
  Turn(
    hub_url: String,
    secret: String,
    name: String,
    turn_id: String,
    token: String,
  )
}

/// What is asked of the sandbox. The hub gets its name.
pub type Action {
  Command
  Start
  Stop
  State
}

/// Why there is no result. `Denied` and `Unavailable` come from the hub: the
/// driver was not called, or the hub did not take its end.
pub type Failure {
  Denied
  Unavailable
  Driver(Refusal)
}

type Operation {
  Operation(url: String, secret: String, name: String, id: String)
}

type Completion {
  Finished
  WaitForSilence
  Unknown
}

/// Two short callbacks fit inside the engine's five-second state request.
const callback_ms = 2000

/// Stop usually takes a moment. This bounds polling, never the admission.
const observe_ms = 60_000

/// What the hub allows one operation: its hosts, `None` for all that the
/// operator allows, and the image and size that its agent names.
pub type Allowance {
  Allowance(
    hosts: Option(List(String)),
    image: Option(String),
    size: Option(String),
  )
}

/// For an operation that no agent narrows or equips.
pub fn anything() -> Allowance {
  Allowance(None, None, None)
}

/// Calls `driver` once, after the hub has admitted it. The operation stays open
/// at the hub while the work may still go on, also when the caller is gone.
/// `driver` gets what the hub allows this operation.
pub fn run(
  access: Access,
  action: Action,
  state: fn(String) -> Result(sandbox.State, Refusal),
  driver: fn(Allowance) -> Result(a, Refusal),
) -> Result(a, Failure) {
  case access {
    Administrator -> driver(anything()) |> result.map_error(Driver)
    Turn(hub_url:, secret:, name:, turn_id:, token:) -> {
      let operation =
        Operation(
          url: hub_url <> "/internal/v1/sandbox-operations/",
          secret:,
          name:,
          id: crypto.strong_random_bytes(16)
            |> bit_array.base16_encode
            |> string.lowercase,
        )
      use reply <- independent
      case admit(operation, action, turn_id, token) {
        Error(failure) -> process.send(reply, Error(failure))
        Ok(allowed) -> {
          let outcome = driver(allowed)
          let answer = result.map_error(outcome, Driver)
          case completion(action, outcome) {
            Finished -> {
              let settled = result.try(finish(operation), fn(_) { answer })
              process.send(reply, settled)
            }
            Unknown -> {
              held(operation)
              process.send(reply, answer)
            }
            WaitForSilence -> {
              // Stop acknowledges acceptance, not completion. The engine can
              // start polling now, without waiting for our own observation.
              process.send(reply, answer)
              observe(operation, state, ffi.monotonic_ms() + observe_ms)
            }
          }
        }
      }
    }
  }
}

/// Losing a connection must not kill the owner of an admission. Losing that
/// owner is not evidence that the work stopped: never finish on DOWN.
fn independent(
  work: fn(Subject(Result(a, Failure))) -> Nil,
) -> Result(a, Failure) {
  let reply = process.new_subject()
  let worker = process.spawn_unlinked(fn() { work(reply) })
  let monitor = process.monitor(worker)
  let answer =
    process.new_selector()
    |> process.select(reply)
    |> process.select_specific_monitor(monitor, fn(_) { Error(Unavailable) })
    |> process.selector_receive_forever
  process.demonitor_process(monitor)
  answer
}

fn completion(action: Action, outcome: Result(a, Refusal)) -> Completion {
  case action {
    State -> Finished
    Command ->
      case outcome {
        Ok(_)
        | Error(sandbox.InvalidName)
        | Error(sandbox.InvalidCommand)
        | Error(sandbox.NotRunning)
        | Error(sandbox.UnknownImage)
        | Error(sandbox.UnknownSize)
        | Error(sandbox.OtherImage)
        | Error(sandbox.OtherSize) -> Finished
        Error(sandbox.Unavailable(_))
        | Error(sandbox.NotReady)
        | Error(sandbox.Failed(_)) -> WaitForSilence
      }
    Start ->
      case outcome {
        // NotReady ends a polling attempt, not a driver call with a lost reply.
        Ok(_)
        | Error(sandbox.InvalidName)
        | Error(sandbox.NotReady)
        | Error(sandbox.UnknownImage)
        | Error(sandbox.UnknownSize)
        | Error(sandbox.OtherImage)
        | Error(sandbox.OtherSize) -> Finished
        // A lost change may still reach the driver *after* a state read.
        Error(sandbox.InvalidCommand)
        | Error(sandbox.Unavailable(_))
        | Error(sandbox.NotRunning)
        | Error(sandbox.Failed(_)) -> Unknown
      }
    Stop ->
      case outcome {
        Ok(_) -> WaitForSilence
        Error(sandbox.InvalidName) -> Finished
        // As for a start.
        Error(sandbox.InvalidCommand)
        | Error(sandbox.Unavailable(_))
        | Error(sandbox.NotRunning)
        | Error(sandbox.NotReady)
        | Error(sandbox.UnknownImage)
        | Error(sandbox.UnknownSize)
        | Error(sandbox.OtherImage)
        | Error(sandbox.OtherSize)
        | Error(sandbox.Failed(_)) -> Unknown
      }
  }
}

fn observe(
  operation: Operation,
  state: fn(String) -> Result(sandbox.State, Refusal),
  deadline: Int,
) -> Nil {
  case state(operation.name) {
    Ok(sandbox.Stopped) | Ok(sandbox.Absent) -> {
      let _ = finish(operation)
      Nil
    }
    Ok(sandbox.Running)
    | Ok(sandbox.Changing)
    | Ok(sandbox.Broken)
    | Error(_) ->
      case ffi.monotonic_ms() >= deadline {
        True -> held(operation)
        False -> {
          process.sleep(250)
          observe(operation, state, deadline)
        }
      }
  }
}

fn held(operation: Operation) -> Nil {
  wisp.log_error("sandbox operation not confirmed finished: " <> operation.id)
}

fn admit(
  operation: Operation,
  action: Action,
  turn_id: String,
  token: String,
) -> Result(Allowance, Failure) {
  let action = case action {
    Command -> "command"
    Start -> "start"
    Stop -> "stop"
    State -> "state"
  }
  case
    post(operation, "admit", [
      #("sandbox", json.string(operation.name)),
      #("action", json.string(action)),
      #("turn_id", json.string(turn_id)),
      #("token", json.string(token)),
    ])
  {
    Ok(#(204, _)) -> Ok(anything())
    Ok(#(200, body)) -> {
      case json.parse_bits(body, allowance()) {
        Ok(allowance) -> Ok(allowance)
        // Without the list the operation must not run.
        Error(_) -> {
          held(operation)
          Error(Unavailable)
        }
      }
    }
    Ok(#(401, _)) | Ok(#(403, _)) | Ok(#(409, _)) | Ok(#(422, _)) ->
      Error(Denied)
    Ok(_) | Error(_) -> {
      // The hub may have committed. Neither retry nor claim it finished.
      held(operation)
      Error(Unavailable)
    }
  }
}

/// A field that the hub may leave out.
fn optional(
  name: String,
  of: decode.Decoder(a),
  next: fn(Option(a)) -> decode.Decoder(b),
) -> decode.Decoder(b) {
  decode.optional_field(name, None, decode.map(of, Some), next)
}

fn allowance() -> decode.Decoder(Allowance) {
  use hosts <- optional("hosts", decode.list(decode.string))
  use image <- optional("image", decode.string)
  use size <- optional("size", decode.string)
  decode.success(Allowance(hosts, image, size))
}

fn finish(operation: Operation) -> Result(Nil, Failure) {
  case post(operation, "finish", []) {
    Ok(#(204, _)) -> Ok(Nil)
    Ok(_) | Error(_) -> {
      held(operation)
      Error(Unavailable)
    }
  }
}

fn post(
  operation: Operation,
  path: String,
  fields: List(#(String, Json)),
) -> Result(#(Int, BitArray), ffi.HttpFailure) {
  let body =
    json.object([#("operation_id", json.string(operation.id)), ..fields])
  ffi.http_post(
    url: operation.url <> path,
    headers: [
      #("authorization", "Bearer " <> operation.secret),
      #("connection", "close"),
    ],
    content_type: "application/json",
    body: body |> json.to_string |> bit_array.from_string,
    timeout_ms: callback_ms,
  )
  |> result.map(fn(reply) { #(reply.0, reply.2) })
}
