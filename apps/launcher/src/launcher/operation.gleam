//// Scoped access is one durable admission per driver call. Only the worker
//// making that call can report its end, even if the engine disconnects.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox.{type Refusal}
import wisp

/// One request over the launcher-to-hub transport.
pub type Post =
  fn(String, List(#(String, String)), String, BitArray, Int) ->
    Result(ffi.HttpReply, ffi.HttpFailure)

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
    send: Post,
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

pub type Operation {
  Operation(
    url: String,
    secret: String,
    name: String,
    id: String,
    action: Action,
    turn_id: String,
    token: String,
    send: Post,
  )
}

type Completion {
  Finished
  WaitForSilence
  Unknown
}

/// How long the hub may take to answer. A busy one refuses only after two to
/// four seconds, and an answer that comes after that is lost, so whoever has the
/// time waits longer. The engine gives a state request five seconds, and it has
/// two callbacks; a stop answers after one. A start has more than a minute, and
/// so has a command.
fn callback_ms(action: Action) -> Int {
  case action {
    State -> 2000
    Stop -> 4000
    Command | Start -> 10_000
  }
}

/// The first pause between two withdrawals. Each next one is twice as long.
const first_pause_ms = 1000

const longest_pause_ms = 30_000

/// A hub that is silent for longer is not just busy.
const withdraw_ms = 300_000

/// Nobody waits for the answer to a withdrawal.
const withdraw_callback_ms = 10_000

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
/// Scoped commands can call back under this exact admission.
pub fn run(
  access: Access,
  action: Action,
  state: fn(String) -> Result(sandbox.State, Refusal),
  driver: fn(Allowance, Option(Operation)) -> Result(a, Refusal),
) -> Result(a, Failure) {
  case access {
    Administrator -> driver(anything(), None) |> result.map_error(Driver)
    Turn(hub_url:, secret:, name:, turn_id:, token:, send:) -> {
      let operation =
        Operation(
          url: hub_url <> "/internal/v1/sandbox-operations/",
          secret:,
          name:,
          id: crypto.strong_random_bytes(16)
            |> bit_array.base16_encode
            |> string.lowercase,
          action:,
          turn_id:,
          token:,
          send:,
        )
      use reply <- independent
      case admit(operation) {
        Error(NotAdmitted) -> process.send(reply, Error(Denied))
        Error(NotKnown) -> {
          // The engine does not wait for the withdrawal.
          process.send(reply, Error(Unavailable))
          withdraw(operation, first_pause_ms, ffi.monotonic_ms() + withdraw_ms)
        }
        Ok(allowed) -> {
          let outcome = driver(allowed, Some(operation))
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

type NoAdmission {
  NotAdmitted
  /// The hub may have admitted the operation, or may still do so. Also when it
  /// admitted it with an allowance that cannot be read.
  NotKnown
}

/// What the hub allows the operation beyond the ceiling of the operator.
fn admit(operation: Operation) -> Result(Allowance, NoAdmission) {
  let answer =
    post(operation, "admit", proof(operation), callback_ms(operation.action))
  case answer {
    Ok(#(204, _)) -> Ok(anything())
    Ok(#(200, body)) -> {
      case json.parse_bits(body, allowance()) {
        Ok(allowance) -> Ok(allowance)
        // Without what it may get the operation must not run.
        Error(_) -> Error(NotKnown)
      }
    }
    Ok(#(401, _)) | Ok(#(403, _)) | Ok(#(409, _)) | Ok(#(422, _)) ->
      Error(NotAdmitted)
    Ok(_) | Error(_) -> Error(NotKnown)
  }
}

/// The driver was not called and never will be, so an open admission would only
/// hold the sandbox for nothing. Asking twice is safe: after the first
/// withdrawal the hub refuses a late admission.
fn withdraw(operation: Operation, pause: Int, deadline: Int) -> Nil {
  case post(operation, "withdraw", proof(operation), withdraw_callback_ms) {
    Ok(#(204, _)) -> Nil
    // Another answer will not come, also not from a hub without this route.
    Ok(#(401, _))
    | Ok(#(403, _))
    | Ok(#(404, _))
    | Ok(#(409, _))
    | Ok(#(422, _)) -> held(operation)
    Ok(_) | Error(_) ->
      case ffi.monotonic_ms() + pause < deadline {
        False -> held(operation)
        True -> {
          process.sleep(pause)
          withdraw(operation, int.min(pause * 2, longest_pause_ms), deadline)
        }
      }
  }
}

fn proof(operation: Operation) -> List(#(String, Json)) {
  let action = case operation.action {
    Command -> "command"
    Start -> "start"
    Stop -> "stop"
    State -> "state"
  }
  [#("action", json.string(action)), ..credentials(operation, [])]
}

fn credentials(
  operation: Operation,
  fields: List(#(String, Json)),
) -> List(#(String, Json)) {
  [
    #("sandbox", json.string(operation.name)),
    #("turn_id", json.string(operation.turn_id)),
    #("token", json.string(operation.token)),
    ..fields
  ]
}

pub fn keyed(
  operation: Operation,
  path: String,
  fields: List(#(String, Json)),
) -> Result(#(Int, BitArray), ffi.HttpFailure) {
  post(operation, path, credentials(operation, fields), 15_000)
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
  case post(operation, "finish", [], callback_ms(operation.action)) {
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
  timeout_ms: Int,
) -> Result(#(Int, BitArray), ffi.HttpFailure) {
  let body =
    json.object([#("operation_id", json.string(operation.id)), ..fields])
  let send = operation.send
  send(
    operation.url <> path,
    [
      #("authorization", "Bearer " <> operation.secret),
      #("connection", "close"),
    ],
    "application/json",
    body |> json.to_string |> bit_array.from_string,
    timeout_ms,
  )
  |> result.map(fn(reply) { #(reply.0, reply.2) })
}
