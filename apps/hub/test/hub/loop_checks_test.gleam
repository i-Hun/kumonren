//// Several loops whose stop conditions are checked at the same time.

import exception
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/loop_checks
import hub/support.{type Turn, Turn}
import hub/trigger_loop
import models
import sessions
import trigger_loops
import triggers

fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  run(context)
}

/// A loop whose first run has answered and waits for its check.
fn answered(context: Context, condition: String) -> String {
  let #(id, turn) = started(context, condition)
  finish(context, turn)
  id
}

/// A loop whose first run works.
fn started(context: Context, condition: String) -> #(String, Turn) {
  let session = support.fresh("loop-check")
  let opening = support.claimed(context, session)
  finish(context, opening)
  let id = support.fresh("checked-loop")
  let now = context.clock.now()
  let assert Ok(True) =
    trigger_loops.create(
      context.database,
      id:,
      person_id: "local",
      name: id,
      prompt: "Check " <> id,
      conversation: session,
      session_id: session,
      settings: trigger_loops.Settings(3, 10_000_000, 50, 50, Some(condition)),
      now: now - 2,
    )
  trigger_loop.pass(context, now:)
  let assert Ok([_, tick]) =
    sessions.read_session(context.turns, session_id: session)
  let #(claim_key, body) = support.claim_until(context, tick.text, 100)
  let turn =
    Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  #(id, turn)
}

fn finish(context: Context, turn: Turn) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "end", [
      #("answer", json.string("{\"text\":\"In transit\"}")),
      #("private_draft", json.string("")),
    ])
  Nil
}

fn next_at(context: Context, id: String) -> Option(Int) {
  let assert Ok(all) = triggers.of_person(context.database, "local")
  let assert Ok(loop) = list.find(all, fn(one) { one.id == id })
  loop.next_at
}

fn goes_on(context: Context, id: String, tries: Int) -> Bool {
  case next_at(context, id), tries {
    Some(_), _ -> True
    None, 0 -> False
    None, _ -> {
      process.sleep(20)
      goes_on(context, id, tries - 1)
    }
  }
}

/// A provider that answers, but for the condition "Hangs" only when it is told.
fn provider(asked: Subject(#(String, Subject(Nil)))) -> models.Provider {
  use request <- models.provider
  let release = process.new_subject()
  process.send(asked, #(request.request_id, release))
  case string.contains(request.input, "Hangs") {
    True -> {
      let _ = process.receive(release, within: 20_000)
      Nil
    }
    False -> Nil
  }
  Ok(models.Answer(
    model: request.route,
    output: "{\"content\":\"CONTINUE\",\"tool_calls\":[]}",
    input_tokens: 100,
    output_tokens: 10,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  ))
}

pub fn a_check_that_hangs_holds_no_other_loop_test() -> Nil {
  use context <- with_hub
  let slow = answered(context, "Hangs")
  let asked = process.new_subject()
  let context = Context(..context, provider: Some(provider(asked)))
  let assert Ok(checks) = loop_checks.start(context, period_ms: 20, at_once: 2)
  use <- exception.defer(fn() {
    process.unlink(checks.pid)
    process.kill(checks.pid)
  })
  let assert Ok(#(first, release)) = process.receive(asked, within: 5000)
  // One that answers later, and passes of the hub in between.
  let quick = answered(context, "Delivered")
  assert goes_on(context, quick, 250)
  assert next_at(context, slow) == None
  let assert Ok(#(second, _)) = process.receive(asked, within: 0)
  assert first != second
  process.sleep(200)
  assert process.receive(asked, within: 0) == Error(Nil)
  process.send(release, Nil)
  assert goes_on(context, slow, 250)
  assert process.receive(asked, within: 0) == Error(Nil)
}

pub fn only_a_few_checks_run_at_once_test() -> Nil {
  use context <- with_hub
  let #(first, one) = started(context, "Hangs")
  let #(second, other) = started(context, "Hangs")
  finish(context, one)
  finish(context, other)
  let asked = process.new_subject()
  let context = Context(..context, provider: Some(provider(asked)))
  let assert Ok(checks) = loop_checks.start(context, period_ms: 20, at_once: 1)
  use <- exception.defer(fn() {
    process.unlink(checks.pid)
    process.kill(checks.pid)
  })
  let assert Ok(#(_, release)) = process.receive(asked, within: 5000)
  process.sleep(200)
  assert process.receive(asked, within: 0) == Error(Nil)
  process.send(release, Nil)
  let assert Ok(#(_, release)) = process.receive(asked, within: 5000)
  process.send(release, Nil)
  assert goes_on(context, first, 250) && goes_on(context, second, 250)
}

/// The first hub died while its model was asked, so its loop has to wait.
pub fn a_check_that_another_hub_began_holds_no_other_loop_test() -> Nil {
  use context <- with_hub
  let slow = answered(context, "Hangs")
  let asked = process.new_subject()
  let context = Context(..context, provider: Some(provider(asked)))
  let assert Ok(dead) = loop_checks.start(context, period_ms: 20, at_once: 1)
  let assert Ok(#(_, release)) = process.receive(asked, within: 5000)
  process.unlink(dead.pid)
  process.kill(dead.pid)
  let quick = answered(context, "Delivered")
  let assert Ok(checks) = loop_checks.start(context, period_ms: 20, at_once: 1)
  use <- exception.defer(fn() {
    process.unlink(checks.pid)
    process.kill(checks.pid)
  })
  assert goes_on(context, quick, 250)
  assert next_at(context, slow) == None
  process.send(release, Nil)
  assert goes_on(context, slow, 250)
}
