//// The launcher as the engine sees it: one sandbox, whose name and key came
//// with the turn. No operation takes a name, so no model can reach another one.

import agent_loop.{type SandboxFailure, type SandboxOutput}
import engine/hub_client.{type Sandbox}
import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/json
import gleam/result

pub type State {
  Absent
  Running
  Changing
  Stopped
  Broken
}

pub type Launcher {
  Launcher(
    start: fn() -> Result(Nil, Nil),
    /// Runs the text of a command for so many seconds. It is sent once: after an
    /// unknown outcome the command may have run.
    run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
    /// The stop only begins here, `state` tells when it is done.
    stop: fn() -> Result(Nil, Nil),
    state: fn() -> Result(State, Nil),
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

pub type Method {
  Get
  Put
  Post
}

pub type Call {
  Call(method: Method, url: String, key: String, body: String, timeout_ms: Int)
}

/// Status and body of the reply. An error means that no reply came.
pub type Send =
  fn(Call) -> Result(#(Int, String), Nil)

pub fn http(sandbox: Sandbox, turn_id: String, token: String) -> Launcher {
  over(send(_, turn_id, token), sandbox)
}

pub fn over(send: Send, sandbox: Sandbox) -> Launcher {
  let ask = fn(method, action, body, timeout_ms) {
    let url = sandbox.url <> "/v1/sandboxes/" <> sandbox.name <> action
    send(Call(method:, url:, key: sandbox.key, body:, timeout_ms:))
  }
  Launcher(
    start: fn() { start(fn() { ask(Put, "", "", start_ms) }, start_attempts) },
    run: fn(command, seconds) {
      let body =
        json.object([
          #("command", json.string(command)),
          #("timeout_seconds", json.int(seconds)),
        ])
        |> json.to_string
      ask(Post, "/commands", body, seconds * 1000 + spare_ms) |> outcome
    },
    stop: fn() {
      case ask(Post, "/stop", "{}", stop_ms) {
        Ok(#(204, _)) -> Ok(Nil)
        Ok(_) | Error(Nil) -> Error(Nil)
      }
    },
    state: fn() {
      case ask(Get, "", "", stop_ms) {
        Ok(#(200, body)) ->
          json.parse(body, state_decoder()) |> result.replace_error(Nil)
        Ok(_) | Error(Nil) -> Error(Nil)
      }
    },
  )
}

fn start(
  ask: fn() -> Result(#(Int, String), Nil),
  attempts: Int,
) -> Result(Nil, Nil) {
  case ask() {
    Ok(#(204, _)) -> Ok(Nil)
    Ok(#(503, _)) | Error(Nil) if attempts > 1 -> {
      process.sleep(start_pause_ms)
      start(ask, attempts - 1)
    }
    Ok(_) | Error(Nil) -> Error(Nil)
  }
}

fn outcome(
  reply: Result(#(Int, String), Nil),
) -> Result(SandboxOutput, SandboxFailure) {
  case reply {
    Ok(#(200, body)) ->
      json.parse(body, output_decoder())
      |> result.replace_error(agent_loop.sandbox_unavailable())
    Ok(#(status, body)) if status >= 400 && status < 500 ->
      case json.parse(body, decode.at(["error"], decode.string)) {
        Ok("not_running") if status == 409 ->
          Error(agent_loop.sandbox_not_running())
        Ok("") | Error(_) -> Error(agent_loop.sandbox_unavailable())
        Ok(code) -> Error(agent_loop.sandbox_refused(code))
      }
    Ok(_) | Error(Nil) -> Error(agent_loop.sandbox_unavailable())
  }
}

fn output_decoder() -> Decoder(SandboxOutput) {
  use exit_code <- decode.field("exit_code", decode.int)
  use timed_out <- decode.field("timed_out", decode.bool)
  use cut <- decode.field("cut", decode.bool)
  use text <- decode.field("output", decode.string)
  decode.success(agent_loop.sandbox_output(text:, exit_code:, timed_out:, cut:))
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

fn send(
  call: Call,
  turn_id: String,
  token: String,
) -> Result(#(Int, String), Nil) {
  let Call(method:, url:, key:, body:, timeout_ms:) = call
  let headers = [
    #("authorization", "Bearer " <> key),
    #("x-kumoren-turn-id", turn_id),
    #("x-kumoren-turn-token", token),
    #("connection", "close"),
  ]
  let reply = case method {
    Get -> ffi.http_request(ffi.HttpGet, url:, headers:, timeout_ms:)
    Put ->
      ffi.http_request(
        ffi.HttpBody("put", "", <<>>),
        url:,
        headers:,
        timeout_ms:,
      )
    Post ->
      ffi.http_post(
        url:,
        headers:,
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
  }
  use #(status, _, body) <- result.try(reply |> result.replace_error(Nil))
  bit_array.to_string(body) |> result.map(fn(text) { #(status, text) })
}
