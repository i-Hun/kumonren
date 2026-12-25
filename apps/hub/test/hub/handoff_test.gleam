//// Handoff over HTTP, with real leases on the database shared by two hubs.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/live
import hub/stop_closer
import hub/support.{type Turn}
import identity
import pog
import sessions

const lost = #(409, "{\"error\":\"claim_lost\"}")

const retired = #(409, "{\"error\":\"turn_finished\"}")

const released = #(200, "{\"state\":\"released\"}")

fn release(ctx: Context, turn: Turn) -> #(Int, String) {
  support.call(ctx, turn, turn.token, "release", "release", [])
}

fn take(ctx: Context) -> Turn {
  let key = support.fresh("claim")
  let assert #(200, body) = support.claim(ctx, key)
  support.Turn(
    support.text_of(body, "turn_id"),
    support.text_of(body, "token"),
    key,
  )
}

/// Fills the places beside the busy sandbox of the person, so that their next
/// conversation waits for it. Nothing else may be waiting.
fn crowd(ctx: Context) -> Nil {
  use _ <- list.each(list.repeat(Nil, sessions.turns_per_person - 1))
  support.claimed(ctx, support.fresh("beside"))
}

fn sandbox_of(body: String) -> String {
  let name = decode.at(["sandbox", "name"], decode.string)
  let assert Ok(name) = json.parse(body, name)
  name
}

pub fn only_the_live_signed_owner_can_hand_off_the_turn_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let id = support.fresh("session")
  let turn = support.claimed(ctx, id)
  assert support.call(ctx, turn, turn.token, "release", "renew", []).0 == 422
  assert support.call(ctx, turn, turn.token, "release", "release", [
      #("claim_number", json.int(2)),
    ]).0
    == 422
  assert ctx.accept_message(id, "edit", "prefer B", "local")
    == Ok(sessions.Accepted(2))
  assert support.claim(ctx, support.fresh("early")) == #(204, "")

  let url = live.serve(ctx) <> "/internal/v1/turns/" <> turn.id <> "/release"
  assert live.post(url, turn.token, "release", "{}") == released
  assert release(ctx, turn) == lost
  assert support.call(ctx, turn, turn.token, "renew", "renew", []) == lost
  assert support.claim(ctx, turn.claim_key) == retired
  let next = take(ctx)
  assert next.id == turn.id
  let assert Ok(grant) =
    identity.verify_turn_token(ctx.turn_key, ctx.clock, next.token, next.id)
  assert grant.claim_number == 2
  assert release(ctx, turn) == lost
  let assert #(200, body) =
    support.call(ctx, next, next.token, "steering", "read", [])
  assert body == "{\"messages\":[{\"sequence\":2,\"text\":\"prefer B\"}]}"
  // The previous claim key must not start an unrelated waiting turn either.
  let assert #(202, _) = support.message(ctx, support.fresh("queued"), "next")
  assert support.claim(ctx, turn.claim_key) == retired
  assert support.claim(ctx, support.fresh("fresh")).0 == 200
}

pub fn handoff_replays_the_paid_answer_without_restoring_the_request_budget_test() -> Nil {
  use db <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let ctx = Context(..support.hub(db, Some(provider)), turn_request_limit: 1)
  support.drain(ctx)
  let ask = fn(turn: Turn, key) {
    support.call(
      ctx,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body(support.model),
    )
  }
  let first = support.claimed(ctx, support.fresh("session"))
  let assert #(200, paid) = ask(first, "first")
  assert release(ctx, first) == released
  assert ask(first, "second") == lost
  let next = take(ctx)
  assert next.id == first.id
  assert ask(next, "first") == #(200, paid)
  assert ask(next, "second")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  assert support.count(sends) == 1
}

/// A hub that lets a person have three turns at once.
fn three_at_once(db: pog.Connection) -> Context {
  Context(
    ..support.hub(db, None),
    turns: sessions.postgres_turns_limited(db, 3),
  )
}

pub fn personal_claims_serialize_across_hubs_until_stop_is_confirmed_test() -> Nil {
  use db <- support.with_database
  let ctx = three_at_once(db)
  support.drain(ctx)
  let sandbox = support.fresh("sandbox")
  let a = support.in_sandbox(ctx, sandbox)
  use replica <- support.with_database
  let b = support.in_sandbox(three_at_once(replica), sandbox)
  let reports = Context(..a, reports: ["a", "b"])
  let other = support.in_sandbox(ctx, support.fresh("other"))
  list.each(["one", "two", "three", "four", "five"], fn(question) {
    let assert #(202, _) = support.message(a, support.fresh("s"), question)
  })
  let results = process.new_subject()
  let hubs = [a, b, a, b, a, b]
  list.each(hubs, fn(hub) {
    process.spawn(fn() {
      let key = support.fresh("engine")
      process.send(results, #(key, support.claim(hub, key)))
    })
  })
  let winners =
    list.filter_map(hubs, fn(_) {
      let assert Ok(#(key, response)) = process.receive(results, within: 5000)
      case response {
        #(200, body) -> Ok(#(key, body))
        #(204, "") -> Error(Nil)
        _ -> panic as "unexpected claim response"
      }
    })
  // One works in the sandbox of the person and the others beside it.
  let assert #([#(key, body)], beside) =
    list.partition(winners, fn(won) { sandbox_of(won.1) == sandbox })
  let more = list.repeat(b, 2 - list.length(beside)) |> list.map(take)
  assert list.length(more) + list.length(beside) == 2
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    )
  let assert Ok(grant) =
    identity.verify_turn_token(a.turn_key, a.clock, turn.token, turn.id)
  let assert #(200, replay) = support.claim(b, key)
  assert support.text_of(replay, "turn_id") == turn.id
  assert support.claim(reports, key) == retired
  assert sessions.stop_turn(a.turns, grant.session_id, turn.id)
    == Ok(sessions.StopAsked)
  assert release(b, turn) == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.claim(b, support.fresh("wait")) == #(204, "")
  // Another sandbox is free.
  let assert #(202, _) = support.message(other, support.fresh("s"), "elsewhere")
  assert take(other).id != turn.id
  assert take(reports).id != turn.id
  let assert #(200, _) =
    support.call(a, turn, turn.token, "stopped", "stopped", [])
  assert take(b).id != turn.id
}

pub fn a_silent_engine_cannot_release_or_replay_after_expiry_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let a = support.in_sandbox(ctx, support.fresh("sandbox"))
  let turn =
    support.claimed(Context(..a, claim_seconds: 1), support.fresh("session"))
  process.sleep(1100)
  assert release(a, turn) == lost
  assert support.claim(a, turn.claim_key) == retired
  assert support.claim(ctx, support.fresh("report")) == #(204, "")
  let next = take(a)
  assert next.id == turn.id
  assert release(a, turn) == lost
  assert support.call(a, next, next.token, "renew", "renew", []).0 == 200
}

pub fn a_short_lease_keeps_the_sandbox_during_stop_but_not_the_right_to_interrupt_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let a = support.in_sandbox(ctx, support.fresh("sandbox"))
  let id = support.fresh("session")
  let turn = support.claimed(Context(..a, claim_seconds: 1), id)
  crowd(a)
  let assert #(202, _) = support.message(a, support.fresh("session"), "waiting")
  assert sessions.stop_turn(a.turns, id, turn.id) == Ok(sessions.StopAsked)
  process.sleep(1100)
  let assert Ok(_) = stop_closer.pass(a.turns)
  assert support.states(a, id) == [sessions.Stopping]
  assert support.claim(a, support.fresh("wait")) == #(204, "")
  assert release(a, turn) == lost
  assert support.call(a, turn, turn.token, "renew", "renew", []) == lost
  let assert #(200, _) =
    support.call(a, turn, turn.token, "stopped", "stopped", [])
  assert take(a).id != turn.id
  assert release(a, turn) == lost
}

pub fn a_stale_release_after_stop_cannot_interrupt_the_next_personal_session_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let a = support.in_sandbox(ctx, support.fresh("sandbox"))
  let id = support.fresh("session")
  let turn = support.claimed(a, id)
  assert release(a, turn) == released
  assert sessions.stop_turn(a.turns, id, turn.id) == Ok(sessions.StoppedNow)
  let next = support.claimed(a, support.fresh("session"))
  assert release(a, turn) == lost
  assert support.call(a, turn, turn.token, "renew", "renew", []) == lost
  assert support.call(a, next, next.token, "renew", "renew", []).0 == 200
}

pub fn a_handoff_does_not_change_the_sandbox_of_the_turn_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let name = support.fresh("sandbox")
  let a = support.in_sandbox(ctx, name)
  let turn = support.claimed(a, support.fresh("session"))
  assert release(a, turn) == released
  assert support.claim(ctx, support.fresh("report")) == #(204, "")
  let assert #(200, body) = support.claim(a, support.fresh("next"))
  assert support.text_of(body, "turn_id") == turn.id
  assert string.contains(body, "\"name\":\"" <> name <> "\"")
  assert release(a, turn) == lost
}
