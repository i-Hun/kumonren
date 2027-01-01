//// The launcher as the engine sees it: one sandbox, whose name and key came
//// with the turn. No operation takes a name, so no model can reach another one.

import agent_loop.{type SandboxFailure, type SandboxOutput}
import engine/http_reply.{type NoReply, type Reply}
import engine/hub_client.{type Sandbox}
import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result

/// What the sandbox is now. The launcher calls the states by the same names.
pub type State {
  Absent
  Running
  Changing
  Stopped
  Broken
}

/// Why the launcher did not do or tell what was asked.
pub type Failure {
  NoAnswer(NoReply)
  /// It answered, but not with a yes.
  Refused(status: Int)
  UnreadableState(json.DecodeError)
}

/// What the engine may do with its one sandbox.
pub type Launcher {
  Launcher(
    start: fn() -> Result(Nil, Failure),
    /// Runs the text of a command for so many seconds. It is sent once: after an
    /// unknown outcome the command may have run.
    run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
    /// `None` means the identified call is waiting for approval.
    keyed: fn(String, String, Int) ->
      Result(Option(SandboxOutput), SandboxFailure),
    /// Looks up a prior call by journal ID only; never sends the command again.
    resume_keyed: fn(String) -> Result(Option(SandboxOutput), SandboxFailure),
    /// The stop only begins here, `state` tells when it is done.
    stop: fn() -> Result(Nil, Failure),
    state: fn() -> Result(State, Failure),
  )
}

/// For the way there and back, on top of the seconds of the command.
const spare_ms = 60_000

/// The launcher itself waits for a start about a minute.
const start_ms = 90_000

const start_attempts = 3

const start_pause_ms = 1000

/// Short, because a person waits for the stop. Both requests may be repeated.
const stop_ms = 5000

/// The methods of the routes of a sandbox.
pub type Method {
  Get
  Put
  Post
}

/// One request to the launcher. `key` opens one sandbox and no other.
pub type Call {
  Call(method: Method, url: String, key: String, body: String, timeout_ms: Int)
}

/// Sends a call once. Tests pass a fake.
pub type Send =
  fn(Call) -> Reply

/// Every request names the turn and carries its token, so the hub can refuse
/// it. `wait_ms` as in `waiting`.
pub fn http(
  sandbox: Sandbox,
  turn_id: String,
  token: fn() -> String,
  wait_ms: Int,
) -> Launcher {
  waiting(fn(call) { send(call, turn_id, token()) }, sandbox, wait_ms)
}

/// The launcher over any way to send. Only `start` is repeated here.
pub fn over(send: Send, sandbox: Sandbox) -> Launcher {
  waiting(send, sandbox, 0)
}

/// As `over`, but looks so long for a launcher that nobody answers for: of
/// several ones another takes the place of a dead one. With only one launcher
/// each command would lose that time for nothing.
pub fn waiting(send: Send, sandbox: Sandbox, wait_ms: Int) -> Launcher {
  let ask = fn(method, action, body, timeout_ms) {
    let url = sandbox.url <> "/v1/sandboxes/" <> sandbox.name <> action
    send(Call(method:, url:, key: sandbox.key, body:, timeout_ms:))
  }
  let look = fn(method, action, body, timeout_ms) {
    find(
      fn() { ask(method, action, body, timeout_ms) },
      ffi.monotonic_ms() + wait_ms,
    )
  }
  Launcher(
    start: fn() {
      // One time to look for all attempts together.
      let until = ffi.monotonic_ms() + wait_ms
      let put = fn() { ask(Put, "", "", start_ms) }
      start(fn() { find(put, until) }, start_attempts)
    },
    run: fn(command, seconds) {
      let body = command_body(command, seconds, [])
      look(Post, "/commands", body, seconds * 1000 + spare_ms) |> outcome
    },
    keyed: fn(call_id, command, seconds) {
      let body =
        command_body(command, seconds, [
          #("call_id", json.string(call_id)),
        ])
      look(Post, "/commands", body, seconds * 1000 + spare_ms) |> keyed_outcome
    },
    resume_keyed: fn(call_id) {
      let body =
        json.object([#("call_id", json.string(call_id))]) |> json.to_string
      look(Post, "/keyed-resume", body, spare_ms) |> keyed_outcome
    },
    stop: fn() {
      case ask(Post, "/stop", "{}", stop_ms) {
        Ok(#(204, _)) -> Ok(Nil)
        Ok(#(status, _)) -> Error(Refused(status:))
        Error(no_reply) -> Error(NoAnswer(no_reply))
      }
    },
    state: fn() {
      case ask(Get, "", "", stop_ms) {
        Ok(#(200, body)) ->
          json.parse(body, state_decoder()) |> result.map_error(UnreadableState)
        Ok(#(status, _)) -> Error(Refused(status:))
        Error(no_reply) -> Error(NoAnswer(no_reply))
      }
    },
  )
}

fn command_body(
  command: String,
  seconds: Int,
  fields: List(#(String, json.Json)),
) -> String {
  json.object([
    #("command", json.string(command)),
    #("timeout_seconds", json.int(seconds)),
    ..fields
  ])
  |> json.to_string
}

fn keyed_outcome(
  reply: Reply,
) -> Result(Option(SandboxOutput), SandboxFailure) {
  case reply {
    Ok(#(202, _)) -> Ok(None)
    Ok(#(status, body)) if status >= 400 && status < 500 ->
      Error(refusal(
        status,
        body,
        agent_loop.sandbox_refused("launcher refused the keyed call"),
      ))
    _ -> result.map(outcome(reply), Some)
  }
}

/// Without a connection nothing was sent, so even a command may be sent again.
fn find(ask: fn() -> Reply, until: Int) -> Reply {
  let reply = ask()
  let absent = reply == Error(http_reply.Unanswered(ffi.HttpUnreachable))
  case absent && ffi.monotonic_ms() < until {
    True -> {
      process.sleep(start_pause_ms)
      find(ask, until)
    }
    False -> reply
  }
}

fn start(ask: fn() -> Reply, attempts: Int) -> Result(Nil, Failure) {
  case ask() {
    Ok(#(204, _)) -> Ok(Nil)
    Ok(#(503, _)) | Error(_) if attempts > 1 -> {
      process.sleep(start_pause_ms)
      start(ask, attempts - 1)
    }
    Ok(#(status, _)) -> Error(Refused(status:))
    Error(no_reply) -> Error(NoAnswer(no_reply))
  }
}

fn outcome(reply: Reply) -> Result(SandboxOutput, SandboxFailure) {
  case reply {
    Ok(#(200, body)) ->
      json.parse(body, output_decoder())
      |> result.replace_error(agent_loop.sandbox_unavailable)
    Ok(#(status, body)) if status >= 400 && status < 500 ->
      Error(refusal(status, body, agent_loop.sandbox_unavailable))
    Ok(_) | Error(_) -> Error(agent_loop.sandbox_unavailable)
  }
}

fn refusal(
  status: Int,
  body: String,
  unreadable: SandboxFailure,
) -> SandboxFailure {
  case json.parse(body, decode.at(["error"], decode.string)) {
    Ok("not_running") if status == 409 -> agent_loop.sandbox_not_running
    Ok("") | Error(_) -> unreadable
    Ok(code) -> agent_loop.sandbox_refused(code)
  }
}

fn output_decoder() -> Decoder(SandboxOutput) {
  use exit_code <- decode.field("exit_code", decode.int)
  use timed_out <- decode.field("timed_out", decode.bool)
  let ending = case timed_out {
    True -> agent_loop.timed_out
    False -> agent_loop.exited
  }
  use cut <- decode.field("cut", decode.bool)
  let extent = case cut {
    True -> agent_loop.cut
    False -> agent_loop.whole
  }
  use text <- decode.field("output", decode.string)
  decode.success(agent_loop.sandbox_output(text:, exit_code:, ending:, extent:))
}

fn state_decoder() -> Decoder(State) {
  use state <- decode.field("state", decode.string)
  case state {
    "absent" -> decode.success(Absent)
    "running" -> decode.success(Running)
    "changing" -> decode.success(Changing)
    "stopped" -> decode.success(Stopped)
    "broken" -> decode.success(Broken)
    _ -> decode.failure(Broken, "a known state")
  }
}

fn send(call: Call, turn_id: String, token: String) -> Reply {
  let Call(method:, url:, key:, body:, timeout_ms:) = call
  let headers = [
    #("authorization", "Bearer " <> key),
    #("x-kumonren-turn-id", turn_id),
    #("x-kumonren-turn-token", token),
    #("connection", "close"),
  ]
  case method {
    Get -> ffi.http_request(ffi.HttpGet, url:, headers:, timeout_ms:)
    Put -> ffi.http_request(ffi.HttpPut("", <<>>), url:, headers:, timeout_ms:)
    Post ->
      ffi.http_post(
        url:,
        headers:,
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
  }
  |> http_reply.read
}
