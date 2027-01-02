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
import launcher/action.{
  type Action, Command, Finished, Start, State, Stop, Unknown, WaitForSilence,
} as actions
import launcher/protocol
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

/// Why there is no result. `Denied` and `Unavailable` come from the hub: the
/// driver was not called.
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

/// The first pause between two reports. Each next one is twice as long.
const first_pause_ms = 1000

const longest_pause_ms = 30_000

/// Longer than an upgrade of the hub, which first waits for its open requests.
/// The hub closes by itself what it never hears about.
const report_ms = 3_600_000

/// Nobody waits for the answer to these reports.
const report_callback_ms = 10_000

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
/// Scoped commands can call back under this exact admission. `counted` runs all
/// work of a turn, its report to the hub too.
pub fn run(
  access: Access,
  action: Action,
  counted: fn(fn() -> Nil) -> Nil,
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
      use <- counted
      case admit(operation) {
        Error(NotAdmitted) -> process.send(reply, Error(Denied))
        Error(NotKnown) -> {
          // The engine does not wait for the withdrawal.
          process.send(reply, Error(Unavailable))
          report(operation, Withdrawn, report_callback_ms, fn() { Nil })
        }
        Ok(allowed) -> {
          let outcome = driver(allowed, Some(operation))
          let answer = result.map_error(outcome, Driver)
          case actions.completion(action, outcome) {
            // The result is known. A hub that is away for longer holds up the
            // next turn, not this answer.
            Finished ->
              report(operation, Ended, callback_ms(action), fn() {
                process.send(reply, answer)
              })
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

fn observe(
  operation: Operation,
  state: fn(String) -> Result(sandbox.State, Refusal),
  deadline: Int,
) -> Nil {
  case state(operation.name) {
    Ok(sandbox.Stopped) | Ok(sandbox.Absent) ->
      report(operation, Ended, report_callback_ms, fn() { Nil })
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

/// What closes the operation at the hub. Both may be repeated.
type Report {
  /// The driver was not called and never will be, so an open admission would
  /// only hold the sandbox for nothing. The hub refuses a late admission then.
  Withdrawn
  Ended
}

/// Repeats the report until the hub has taken it. `tried` runs after the first
/// try, whatever came of it.
fn report(
  operation: Operation,
  report: Report,
  timeout_ms: Int,
  tried: fn() -> Nil,
) -> Nil {
  let over = told(operation, report, timeout_ms)
  tried()
  case over {
    True -> Nil
    False ->
      repeat(operation, report, first_pause_ms, ffi.monotonic_ms() + report_ms)
  }
}

fn repeat(
  operation: Operation,
  report: Report,
  pause: Int,
  deadline: Int,
) -> Nil {
  case ffi.monotonic_ms() + pause < deadline {
    False -> held(operation)
    True -> {
      process.sleep(pause)
      case told(operation, report, report_callback_ms) {
        True -> Nil
        False ->
          repeat(
            operation,
            report,
            int.min(pause * 2, longest_pause_ms),
            deadline,
          )
      }
    }
  }
}

/// Whether the hub gave its last answer.
fn told(operation: Operation, report: Report, timeout_ms: Int) -> Bool {
  let #(answer, closed_before) = case report {
    Withdrawn -> #(
      post(operation, "withdraw", proof(operation), timeout_ms),
      False,
    )
    // Refused when it is not open: the answer to an earlier try was lost.
    Ended -> #(post(operation, "finish", [], timeout_ms), True)
  }
  case answer {
    Ok(#(204, _)) -> True
    Ok(#(409, _)) if closed_before -> True
    // Another answer will not come, also not from a hub without this route.
    Ok(#(401, _))
    | Ok(#(403, _))
    | Ok(#(404, _))
    | Ok(#(409, _))
    | Ok(#(422, _)) -> {
      held(operation)
      True
    }
    Ok(_) | Error(_) -> False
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

fn post(
  operation: Operation,
  path: String,
  fields: List(#(String, Json)),
  timeout_ms: Int,
) -> Result(#(Int, BitArray), ffi.HttpFailure) {
  let body =
    json.object([#("operation_id", json.string(operation.id)), ..fields])
    |> json.to_string
    |> bit_array.from_string
  let url = operation.url <> path
  let headers = [
    #("authorization", "Bearer " <> operation.secret),
    #("connection", "close"),
    protocol.header,
  ]
  let send = fn() {
    operation.send(url, headers, "application/json", body, timeout_ms)
    |> result.map(fn(reply) { #(reply.0, reply.2) })
  }
  case path {
    "admit" | "keyed-target" -> protocol.preflight(send, wisp.log_error)
    _ -> protocol.noticing(send(), wisp.log_error)
  }
}
