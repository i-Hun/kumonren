//// The lease of a claim over HTTP: the engine that lost it changes nothing and
//// pays for nothing.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/support.{type Turn, Turn}
import pog
import sessions

const claim_lost = #(409, "{\"error\":\"claim_lost\"}")

fn wait_for_the_end_of_a_short_lease() -> Nil {
  process.sleep(1100)
}

/// The turn must be the next one in the queue.
fn claim(context: Context, claim_seconds: Int) -> Turn {
  let key = support.fresh("claim")
  let assert #(200, body) =
    support.claim(Context(..context, claim_seconds:), key)
  Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key: key,
  )
}

fn waiting(context: Context) -> String {
  support.drain(context)
  let session = support.fresh("s")
  let assert #(202, _) = support.message(context, session, "Compare")
  session
}

pub fn the_reply_names_the_length_of_the_lease_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let _ = waiting(context)
  let context = Context(..context, claim_seconds: 45)
  let assert #(200, body) = support.claim(context, support.fresh("claim"))
  assert string.contains(body, "\"claim_seconds\":45")
  // A turn left claimed would come back to a later test after 45 seconds.
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: support.text_of(body, "turn_id"),
      claim_number: 1,
      code: "drained",
    )
  Nil
}

pub fn the_engine_that_lost_the_claim_changes_nothing_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context = support.hub(database, Some(provider)) |> support.comparing
  let #(name, source) = support.document(context)
  let model = support.model_body(support.model)
  let session = waiting(context)
  let a = claim(context, 1)
  wait_for_the_end_of_a_short_lease()
  let b = claim(context, 900)
  assert b.id == a.id
  let tool = support.tool_body("atlas.read", name)
  let assert #(200, _) =
    support.call(context, b, b.token, "tool-calls", "t", tool)
  let finish = support.finish_body(name, support.first_sessions(source))
  list.each(
    [
      #("model-calls", model),
      #("tool-calls", tool),
      #("renew", []),
      #("finish", finish),
      #("fail", [#("code", json.string("engine_stopped"))]),
    ],
    fn(request) {
      assert support.call(context, a, a.token, request.0, "k", request.1)
        == claim_lost
    },
  )
  assert support.count(sends) == 0
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"settled_micro\":0,\"held_micro\":0")

  assert support.call(context, b, b.token, "finish", "f", finish)
    == #(200, "{\"state\":\"done\",\"replayed\":false}")
  // The same answer from the old claim is no repeat of it.
  assert support.call(context, a, a.token, "finish", "f", finish) == claim_lost
  let assert [sessions.Done(..)] = support.states(context, session)
  Nil
}

pub fn another_engine_replays_the_saved_answer_and_pays_once_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider)) |> support.comparing
  let #(name, source) = support.document(context)
  let body = support.model_body(support.model)
  let session = waiting(context)
  let short = Context(..context, claim_seconds: 1)
  let a = claim(short, 1)
  let assert #(200, answered) =
    support.call(short, a, a.token, "model-calls", "m-1", body)
  assert support.text_of(answered, "output") == "synthetic output"
  assert support.count(sends) == 1

  wait_for_the_end_of_a_short_lease()
  let b = claim(context, 900)
  assert b.id == a.id
  assert support.call(context, b, b.token, "model-calls", "m-1", body)
    == #(200, answered)
  assert support.count(sends) == 0

  let other =
    support.model_body_with(
      support.model,
      "{\"messages\":[{\"role\":\"user\",\"content\":\"other\"}]}",
    )
  // Nobody has used the answer yet, and another engine words a request its way.
  assert support.call(context, b, b.token, "model-calls", "m-1", other)
    == #(200, answered)
  assert support.count(sends) == 0

  let assert #(200, _) =
    support.call(
      context,
      b,
      b.token,
      "tool-calls",
      "t",
      support.tool_body("atlas.read", name),
    )
  let finish = support.finish_body(name, support.first_sessions(source))
  assert support.call(context, b, b.token, "finish", "f", finish)
    == #(200, "{\"state\":\"done\",\"replayed\":false}")
  let assert #(200, session_body) = support.read(context, session)
  assert string.contains(session_body, "\"settled_micro\":120,\"held_micro\":0")
  let states = support.states(context, session)
  assert list.length(states) == 1
  let assert [sessions.Done(..)] = states
  Nil
}

pub fn an_accepted_request_extends_the_lease_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context = support.hub(database, Some(provider)) |> support.comparing
  let #(name, _) = support.document(context)
  use #(action, body) <- list.each([
    #("model-calls", support.model_body(support.model)),
    #("tool-calls", support.tool_body("atlas.read", name)),
  ])
  let _ = waiting(context)
  let turn = claim(context, 1)
  let assert #(200, _) =
    support.call(context, turn, turn.token, action, "k", body)
  wait_for_the_end_of_a_short_lease()
  assert support.claim(context, support.fresh("claim")) == #(204, "")
}

pub fn renew_keeps_the_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let session = waiting(context)
  let turn = claim(context, 1)
  let assert #(200, renewed) =
    support.call(context, turn, turn.token, "renew", "renew", [])
  assert support.text_of(renewed, "state") == "running"
  wait_for_the_end_of_a_short_lease()
  assert support.claim(context, support.fresh("claim")) == #(204, "")
  assert support.call(context, turn, turn.token, "fail", "x", [
      #("code", json.string("engine_stopped")),
    ])
    == #(200, "{\"state\":\"failed\",\"replayed\":false}")
  assert support.states(context, session) == [sessions.Failed("engine_stopped")]
}

/// The model took longer than the lease, and another engine has the turn: the
/// late answer of a wrong model must not fail that turn.
pub fn a_late_model_mismatch_does_not_fail_the_turn_of_another_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context = support.hub(database, None)
  let session = waiting(context)
  let turn = claim(context, 1)
  let during = fn() {
    wait_for_the_end_of_a_short_lease()
    let taken = claim(context, 900)
    assert taken.id == turn.id
  }
  let slow =
    Context(
      ..context,
      claim_seconds: 1,
      provider: Some(support.provider(sends, "swapped-model", during)),
    )
  let body = support.model_body(support.model)
  assert support.call(slow, turn, turn.token, "model-calls", "m", body)
    == claim_lost
  assert support.count(sends) == 1
  assert support.states(context, session) == [sessions.Running]
}

/// All hub tests share one database, and the run is longer than a lease or a
/// wait. What `drain` left behind would be the next claim of a later test.
pub fn drain_ends_leased_waiting_and_stopping_turns_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let leased = support.fresh("leased")
  let _ = support.claimed(context, leased)
  let paused = support.fresh("paused")
  let turn = support.claimed(context, paused).id
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(transaction, turn, 1, Some("2999-01-01T00:00:00Z"))
    })
  // A stop without an engine to confirm it, with a message queued behind it.
  let stopping = support.fresh("stopping")
  let stopped = support.claimed(context, stopping).id
  let assert Ok(sessions.Accepted(2)) =
    sessions.accept_message(
      sessions.postgres(database),
      stopping,
      "next",
      "queued",
      "local",
    )
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(context.turns, stopping, stopped)
  support.drain(context)
  let assert Ok(pog.Returned(rows: [left], ..)) =
    pog.query(
      "select count(*) from sessions.turn"
      <> " where state = 'running' and session_id in ($1, $2, $3)",
    )
    |> pog.parameter(pog.text(leased))
    |> pog.parameter(pog.text(paused))
    |> pog.parameter(pog.text(stopping))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(database)
  assert left == 0
}
