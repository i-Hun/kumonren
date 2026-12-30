//// Completion of the exact loop receipt through the ordinary scheduler.

import exception
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/context.{type Context, Context}
import hub/support.{type Turn, Turn}
import hub/trigger_loop
import identity
import models
import sessions
import trigger_loops
import triggers

fn with_tick(run: fn(Context, String, String, Int) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("loop-resolution")
  let opening = support.claimed(context, session)
  finish(context, opening)
  let id = support.fresh("loop-trigger")
  let now = context.clock.now()
  let assert Ok(True) =
    trigger_loops.create(
      database,
      id:,
      person_id: "local",
      name: "Check shipment",
      prompt: "Check shipment",
      conversation: session,
      session_id: session,
      settings: trigger_loops.Settings(3, 10_000_000, 5, 5, Some("Delivered")),
      now:,
    )
  use <- exception.defer(fn() {
    let assert Ok(True) = triggers.remove(database, person_id: "local", id:)
  })
  trigger_loop.pass(context, now: now + 2)
  let assert [_, tick] = entries(context, session)
  let #(claim_key, body) = support.claim_until(context, tick.text, 100)
  finish(
    context,
    Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    ),
  )
  run(context, session, id, now + 3)
}

fn finish(context: Context, turn: Turn) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "end", [
      #("answer", json.string("{\"text\":\"In transit\"}")),
      #("private_draft", json.string("")),
    ])
  Nil
}

fn entries(context: Context, session_id: String) -> List(sessions.Entry) {
  let assert Ok(entries) = sessions.read_session(context.turns, session_id:)
  entries
}

fn schedule(context: Context, id: String) -> triggers.Trigger {
  let assert Ok(schedules) = triggers.of_person(context.database, "local")
  let assert Ok(schedule) =
    list.find(schedules, fn(trigger) { trigger.id == id })
  schedule
}

fn continue(
  request: models.Request,
) -> Result(models.Answer, models.Interrupted) {
  Ok(models.Answer(
    model: request.route,
    output: "{\"content\":\"CONTINUE\",\"tool_calls\":[]}",
    input_tokens: 100,
    output_tokens: 10,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  ))
}

fn undo(context: Context, session: String) -> Nil {
  let assert #(200, _) =
    support.post(
      "/api/v1/sessions/" <> session <> "/undo",
      support.access_token,
      "undo",
      [],
    )
    |> support.send(context, _)
  let assert [_, tick] = entries(context, session)
  assert tick.undone
}

pub fn a_slow_continue_waits_a_full_interval_after_the_verdict_test() -> Nil {
  use context, session, id, at <- with_tick
  let moved = process.new_subject()
  let verdict_at = at + 20
  let clock =
    identity.clock(fn() {
      case process.receive(moved, within: 0) {
        Ok(Nil) -> {
          process.send(moved, Nil)
          verdict_at
        }
        Error(Nil) -> at
      }
    })
  let provider =
    models.provider(fn(request) {
      process.send(moved, Nil)
      continue(request)
    })
  let context = Context(..context, clock:, provider: Some(provider))
  trigger_loop.pass(context, now: at)
  assert schedule(context, id).next_at == Some(verdict_at + 5)
  trigger_loop.pass(context, now: verdict_at + 4)
  assert list.length(entries(context, session)) == 2
}

pub fn an_undone_tick_does_not_reach_the_judge_test() -> Nil {
  use context, session, id, at <- with_tick
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, Nil)
      continue(request)
    })
  let context = Context(..context, provider: Some(provider))
  undo(context, session)
  trigger_loop.pass(context, now: at)
  assert process.receive(sent, within: 0) == Error(Nil)
  assert schedule(context, id).loop_status == Some("message_cancelled")
  trigger_loop.pass(context, now: at + 100)
  assert list.length(entries(context, session)) == 2
}

pub fn an_undo_during_judgement_prevents_the_next_tick_test() -> Nil {
  use context, session, id, at <- with_tick
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, Nil)
      undo(context, session)
      continue(request)
    })
  let context = Context(..context, provider: Some(provider))
  trigger_loop.pass(context, now: at)
  assert process.receive(sent, within: 0) == Ok(Nil)
  assert schedule(context, id).next_at == None
  assert schedule(context, id).loop_status == Some("message_cancelled")
  trigger_loop.pass(context, now: at + 100)
  assert list.length(entries(context, session)) == 2
  assert process.receive(sent, within: 0) == Error(Nil)
}
