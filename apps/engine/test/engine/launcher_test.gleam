//// The adapter to the HTTP routes of the launcher.

import agent_loop
import engine/commands
import engine/fake_hub
import engine/http_reply
import engine/hub_client
import engine/launcher.{type Call, Call, Get, Post, Put}
import engine/sandbox as driver
import ffi
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import mist

const sandbox =
  hub_client.Sandbox(
    url: "http://launcher",
    name: "local",
    key: "sandbox-key",
    home: hub_client.Kept,
  )

/// Gives the replies one after another and keeps the calls.
fn replying(
  replies: List(fake_hub.Reply),
) -> #(launcher.Launcher, process.Subject(Call)) {
  replying_within(replies, 0)
}

fn replying_within(
  replies: List(fake_hub.Reply),
  wait_ms: Int,
) -> #(launcher.Launcher, process.Subject(Call)) {
  let calls = process.new_subject()
  let left = process.new_subject()
  list.each(replies, process.send(left, _))
  let send = fn(call) {
    process.send(calls, call)
    let assert Ok(reply) = process.receive(left, within: 0)
    reply
  }
  #(launcher.waiting(send, sandbox, wait_ms), calls)
}

fn received(calls: process.Subject(a)) -> List(a) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

pub fn a_command_has_its_time_and_a_minute_test() -> Nil {
  let body =
    "{\"exit_code\":1,\"timed_out\":false,\"cut\":true,\"output\":\"text\"}"
  let #(launcher, calls) = replying([Ok(#(200, body))])
  assert launcher.run("ls", 5)
    == Ok(agent_loop.sandbox_output(
      text: "text",
      exit_code: 1,
      ending: agent_loop.exited,
      extent: agent_loop.cut,
    ))
  assert received(calls)
    == [
      Call(
        method: Post,
        url: "http://launcher/v1/sandboxes/local/commands",
        key: "sandbox-key",
        body: "{\"command\":\"ls\",\"timeout_seconds\":5}",
        timeout_ms: 65_000,
      ),
    ]
}

pub fn a_lost_keyed_callback_keeps_the_command_open_without_retry_test() -> Nil {
  let #(launcher, calls) =
    replying([Ok(#(503, "{\"error\":\"outcome_unknown\"}"))])
  let door = commands.start(open: 0)
  assert driver.run(launcher, door, "kumonren-get ./probe", 5)
    == Error(agent_loop.sandbox_unavailable)
  assert commands.close(door) == 1
  commands.end(door)
  let assert [Call(method: Post, ..)] = received(calls)
  Nil
}

/// A command is sent once, whatever the launcher says.
pub fn only_a_clear_refusal_means_that_a_command_did_not_run_test() -> Nil {
  let unknown = agent_loop.sandbox_unavailable
  use #(reply, failure) <- list.each([
    #(fake_hub.no_reply, unknown),
    #(Ok(#(200, "{}")), unknown),
    #(Ok(#(200, "not json")), unknown),
    #(Ok(#(302, "")), unknown),
    #(Ok(#(500, "{\"error\":\"internal\"}")), unknown),
    #(Ok(#(503, "{\"error\":\"outcome_unknown\"}")), unknown),
    #(Ok(#(409, "{\"error\":\"not_running\"}")), agent_loop.sandbox_not_running),
    #(Ok(#(409, "{}")), unknown),
    #(Ok(#(403, "not json")), unknown),
    #(Ok(#(422, "{\"error\":42}")), unknown),
    #(Ok(#(400, "{\"error\":\"\"}")), unknown),
    #(
      Ok(#(401, "{\"error\":\"unauthorized\"}")),
      agent_loop.sandbox_refused("unauthorized"),
    ),
    #(
      Ok(#(422, "{\"error\":\"invalid_command\"}")),
      agent_loop.sandbox_refused("invalid_command"),
    ),
  ])
  let #(launcher, calls) = replying([reply])
  assert launcher.run("ls", 5) == Error(failure)
  assert list.length(received(calls)) == 1
}

pub fn a_start_is_repeated_while_the_outcome_is_unknown_test() -> Nil {
  let busy = Ok(#(503, "{\"error\":\"not_ready\"}"))
  use #(replies, outcome) <- list.each([
    #([Ok(#(204, ""))], Ok(Nil)),
    #([fake_hub.no_reply, busy, Ok(#(204, ""))], Ok(Nil)),
    #([busy, busy, busy], Error(launcher.Refused(503))),
    #([Ok(#(500, ""))], Error(launcher.Refused(500))),
    #([Ok(#(401, ""))], Error(launcher.Refused(401))),
  ])
  let #(launcher, calls) = replying(replies)
  assert launcher.start() == outcome
  let start =
    Call(
      method: Put,
      url: "http://launcher/v1/sandboxes/local",
      key: "sandbox-key",
      body: "",
      timeout_ms: 90_000,
    )
  assert received(calls) == list.map(replies, fn(_) { start })
}

/// Nothing was sent, so not even a command can run twice.
pub fn a_command_waits_for_the_launcher_that_takes_over_test() -> Nil {
  let absent = Error(http_reply.Unanswered(ffi.HttpUnreachable))
  let refusal = Ok(#(409, "{\"error\":\"not_running\"}"))
  let #(launcher, calls) = replying_within([absent, absent, refusal], 30_000)
  assert launcher.run("ls", 5) == Error(agent_loop.sandbox_not_running)
  assert list.length(received(calls)) == 3
}

/// A turn issues several commands, and each would wait.
pub fn a_command_without_any_launcher_fails_at_once_test() -> Nil {
  let absent = Error(http_reply.Unanswered(ffi.HttpUnreachable))
  let #(launcher, calls) = replying([absent])
  assert launcher.run("ls", 5) == Error(agent_loop.sandbox_unavailable)
  assert list.length(received(calls)) == 1
}

pub fn the_attempts_of_a_start_share_one_wait_test() -> Nil {
  let absent = Error(http_reply.Unanswered(ffi.HttpUnreachable))
  // Two looks within the wait, then the two attempts that are left.
  let #(launcher, calls) =
    replying_within([absent, absent, absent, absent], 900)
  assert launcher.start() == Error(launcher.NoAnswer(no_launcher))
  assert list.length(received(calls)) == 4
}

const no_launcher = http_reply.Unanswered(ffi.HttpUnreachable)

pub fn a_stop_and_the_state_after_it_test() -> Nil {
  let #(launcher, calls) =
    replying([
      Ok(#(204, "")),
      Ok(#(503, "")),
      Ok(#(200, "{\"state\":\"changing\"}")),
      Ok(#(200, "{\"state\":\"stopped\"}")),
      Ok(#(200, "{\"state\":\"gone\"}")),
      fake_hub.no_reply,
    ])
  assert launcher.stop() == Ok(Nil)
  assert launcher.stop() == Error(launcher.Refused(503))
  assert launcher.state() == Ok(launcher.Changing)
  assert launcher.state() == Ok(launcher.Stopped)
  let assert Error(launcher.UnreadableState(_)) = launcher.state()
  let assert Error(launcher.NoAnswer(_)) = launcher.state()
  let routes =
    list.map(received(calls), fn(call) { #(call.method, call.url, call.key) })
  let stop = #(Post, "http://launcher/v1/sandboxes/local/stop", "sandbox-key")
  let state = #(Get, "http://launcher/v1/sandboxes/local", "sandbox-key")
  assert routes == [stop, stop, state, state, state, state]
}

/// The real requests, against a server on this computer.
pub fn every_operation_goes_over_http_test() -> Nil {
  let seen = process.new_subject()
  let port = process.new_subject()
  let handler = fn(received: request.Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(received, 1000)
    let assert Ok(body) = bit_array.to_string(read.body)
    process.send(seen, #(
      read.method,
      read.path,
      #(
        request.get_header(read, "authorization"),
        request.get_header(read, "x-kumonren-turn-id"),
        request.get_header(read, "x-kumonren-turn-token"),
      ),
      body,
    ))
    let #(status, reply) = case read.path {
      "/v1/sandboxes/local/commands" -> #(
        200,
        "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"é\"}",
      )
      "/v1/sandboxes/local/stop" -> #(204, "")
      _ ->
        case read.method {
          http.Put -> #(204, "")
          _ -> #(200, "{\"state\":\"running\"}")
        }
    }
    response.new(status)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
  }
  let assert Ok(_) =
    mist.new(handler)
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let url = "http://127.0.0.1:" <> int.to_string(number)
  let launcher =
    launcher.http(
      hub_client.Sandbox(..sandbox, url:),
      "t1",
      fn() { "signed-grant" },
      0,
    )

  assert launcher.start() == Ok(Nil)
  assert launcher.state() == Ok(launcher.Running)
  let assert Ok(output) = launcher.run("printf é", 5)
  assert output.text == "é"
  assert launcher.stop() == Ok(Nil)

  let key = #(Ok("Bearer sandbox-key"), Ok("t1"), Ok("signed-grant"))
  assert received(seen)
    == [
      #(http.Put, "/v1/sandboxes/local", key, ""),
      #(http.Get, "/v1/sandboxes/local", key, ""),
      #(
        http.Post,
        "/v1/sandboxes/local/commands",
        key,
        "{\"command\":\"printf é\",\"timeout_seconds\":5}",
      ),
      #(http.Post, "/v1/sandboxes/local/stop", key, "{}"),
    ]
}
