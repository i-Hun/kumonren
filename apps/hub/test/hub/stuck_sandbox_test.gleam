//// The hub stops a sandbox whose launcher never told the end of its work, and
//// only then lets the next turn in.

import audit
import gleam/bit_array
import gleam/bytes_tree
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method, Get, Post}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/option.{None, Some}
import gleam/result
import hub/action_log_support
import hub/sandbox_look.{type Box, Box}
import hub/sandbox_reaper
import hub/sandbox_reaper_test
import hub/stuck_sandbox
import hub/support
import mist
import people
import pog
import session_sandboxes
import sessions

pub fn the_next_turn_waits_until_the_stuck_sandbox_was_stopped_test() -> Nil {
  use database <- support.with_database
  let assert Ok(_) = session_sandboxes.finish_all(database)
  let name = support.fresh("stuck")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("first")
  let turn = support.claimed(context, session)
  let id = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  let admitted =
    session_sandboxes.admit(
      database,
      id,
      name,
      "command",
      turn.id,
      session,
      1,
      fn(_, _) { Ok(Nil) },
    )
  assert admitted == Ok(sessions.operation_changed)
  let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, "lost")
  let assert #(202, _) = support.message(context, support.fresh("next"), "next")
  let claim = fn() { support.claim(context, support.fresh("claim")) }

  let asked = process.new_subject()
  let pass = fn(outcome) {
    let launcher =
      sandbox_reaper.Launcher(
        ..sandbox_reaper_test.removal(fn(_) { Ok(Nil) }),
        stop: fn(name) {
          process.send(asked, name)
          outcome
        },
      )
    assert sandbox_reaper.pass(database, launcher) == Ok(Nil)
    process.receive(asked, 0)
  }
  let stops = fn() {
    action_log_support.after(database, 0)
    |> action_log_support.targeting("turn/" <> turn.id)
    |> action_log_support.named("sandbox.stop")
    |> action_log_support.who
  }
  // The command may still be running.
  assert pass(Ok(Nil)) == Error(Nil)
  an_hour_passes(database)
  assert pass(Error(stuck_sandbox.StillThere("running"))) == Ok(name)
  assert claim().0 == 204
  assert pass(Ok(Nil)) == Error(Nil)
  an_hour_passes(database)
  assert stops() == []
  assert pass(Ok(Nil)) == Ok(name)
  let local = Some(people.local_user.id)
  assert stops() == [#("sandbox.stop", audit.Installation, local, audit.Done)]
  let assert #(200, body) = claim()
  assert support.text_of(body, "question") == "next"
}

fn an_hour_passes(database: pog.Connection) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update sessions.sandbox_operation"
      <> " set admitted_at = admitted_at - interval '1 hour'"
      <> " where finished_at is null",
    )
    |> pog.execute(database)
  Nil
}

type Asked =
  #(Method, String, String)

/// A launcher that answers a stop with this status and then gives these states
/// one after another. Returns its address and what it was asked.
fn launcher(status: Int, states: List(String)) -> #(Box, Subject(Asked)) {
  let seen = process.new_subject()
  let ready = process.new_subject()
  process.spawn(fn() {
    let questions = process.new_subject()
    process.send(ready, questions)
    give(questions, states)
  })
  let assert Ok(questions) = process.receive(ready, 2000)
  let ports = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(request) {
      let token =
        request.get_header(request, "authorization") |> result.unwrap("none")
      process.send(seen, #(request.method, request.path, token))
      let #(status, body) = case request.method {
        Get -> #(200, process.call(questions, 2000, fn(reply) { reply }))
        _ -> #(status, "")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let url = "http://127.0.0.1:" <> int.to_string(port)
  #(Box(url, "launcher-token", "ann"), seen)
}

fn give(questions: Subject(Subject(String)), states: List(String)) -> Nil {
  case states {
    [] -> Nil
    [state, ..rest] -> {
      let assert Ok(reply) = process.receive(questions, 5000)
      process.send(reply, "{\"state\":\"" <> state <> "\"}")
      give(questions, rest)
    }
  }
}

pub fn a_stop_is_over_when_the_sandbox_is_seen_stopped_test() -> Nil {
  let #(box, seen) = launcher(204, ["running", "changing", "stopped"])
  assert stuck_sandbox.stop(box) == Ok(Nil)
  let token = "Bearer launcher-token"
  let take = fn() { process.receive(seen, 0) }
  assert take() == Ok(#(Post, "/v1/sandboxes/ann/stop", token))
  assert take() == Ok(#(Get, "/v1/sandboxes/ann", token))
  assert take() == Ok(#(Get, "/v1/sandboxes/ann", token))
  assert take() == Ok(#(Get, "/v1/sandboxes/ann", token))
  assert take() == Error(Nil)
}

pub fn a_stop_that_was_not_accepted_or_seen_is_no_stop_test() -> Nil {
  let #(box, _) = launcher(503, [])
  assert stuck_sandbox.stop(box) == Error(stuck_sandbox.NotAccepted(503))
  let #(box, _) = launcher(204, [])
  let assert Error(stuck_sandbox.LookFailed(_)) = stuck_sandbox.stop(box)
  Nil
}
