//// Completed ticks recover their one paid judgement even at the loop ceiling.

import autonomy_store
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/autonomy
import hub/context.{type Context, Context}
import hub/send_support
import hub/support.{type Turn, Turn}
import hub/trigger_loop
import identity
import models
import person_autonomy
import sessions
import storage
import trigger_loops
import triggers
import usage
import usage_loop

// The input costs less than one microdollar; output can cost up to 100.
const ceiling = 101

const price_version = "judge-recovery"

const interval = 5

const handshake_ms = 5000

fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  let context = Context(..support.hub(database, None), autonomy: autonomy.Full)
  support.drain(context)
  let assert Ok(route) =
    models.route(
      name: context.model,
      price_version:,
      input_price: 1,
      output_price: 1_000_000,
      max_output_tokens: ceiling - 1,
    )
  run(Context(..context, route:))
}

fn completed_tick(context: Context) -> #(String, Int, String) {
  let session = support.fresh("judge-recovery")
  let opening = support.claimed(context, session)
  let assert Ok(Nil) = {
    use tx <- storage.transaction(context.database, autonomy_store.NotStored)
    autonomy_store.set_conversation(
      tx,
      person: "local",
      session_id: session,
      value: Some(person_autonomy.Conversation(
        person_autonomy.Chosen(person_autonomy.Yolo),
        None,
      )),
    )
  }
  let args =
    json.object([
      #("action", json.string("add")),
      #("name", json.string(session)),
      #("prompt", json.string("Check the order " <> session)),
      #(
        "loop",
        json.object([
          #("max_ticks", json.int(2)),
          #("spend_micro", json.int(ceiling)),
          #("interval_seconds", json.int(interval)),
          #("stop_condition", json.string("The order is delivered")),
        ]),
      ),
    ])
  let assert "scheduled, id: " <> id =
    support.call(context, opening, opening.token, "send", "send", [
      #("call_id", json.string("schedule-loop")),
      #("tool", json.string("schedule")),
      #("arguments", json.string(json.to_string(args))),
    ])
    |> send_support.content
  finish(context, opening, "Initial answer")
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let now = seconds + 2
  trigger_loop.pass(context, now:)
  let assert Ok([_, entry]) =
    sessions.read_session(context.turns, session_id: session)
  let #(claim_key, body) = support.claim_until(context, entry.text, 100)
  let tick =
    Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  finish(context, tick, "In transit")
  #(id, now + 1, "loop-judge-" <> tick.id)
}

fn finish(context: Context, turn: Turn, text: String) -> Nil {
  let answer = json.object([#("text", json.string(text))]) |> json.to_string
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "end", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("")),
    ])
  Nil
}

fn schedule(context: Context, id: String) -> triggers.Trigger {
  let assert Ok(schedules) = triggers.of_person(context.database, "local")
  let assert Ok(found) =
    list.find(schedules, fn(schedule) { schedule.id == id })
  found
}

fn remove(context: Context, id: String) -> Nil {
  let assert Ok(True) =
    triggers.remove(context.database, person_id: "local", id:)
  Nil
}

fn verdict(request: models.Request, value: String) -> models.Answer {
  models.Answer(
    model: request.route,
    output: "{\"content\":\"" <> value <> "\",\"tool_calls\":[]}",
    input_tokens: 100,
    output_tokens: 10,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  )
}

pub fn a_held_judge_at_the_ceiling_keeps_its_slot_until_the_cheaper_verdict_test() -> Nil {
  use context <- with_hub
  let #(id, now, request_id) = completed_tick(context)
  let database = context.database
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      let release = process.new_subject()
      process.send(sent, #(request.request_id, release))
      let assert Ok(Nil) = process.receive(release, within: handshake_ms)
      Ok(verdict(request, "CONTINUE"))
    })
  let context =
    Context(
      ..context,
      provider: Some(provider),
      clock: identity.clock(fn() { now }),
    )
  let finished = process.new_subject()
  process.spawn_unlinked(fn() {
    process.send(finished, trigger_loop.pass(context, now:))
  })
  let assert Ok(#(sent_id, release)) =
    process.receive(sent, within: handshake_ms)
  assert sent_id == request_id
  assert usage_loop.used(database, id) == Ok(ceiling)
  trigger_loop.pass(context, now: now + 1)
  let assert Ok(pending) = trigger_loops.pending(database)
  let while_held = schedule(context, id)
  process.send(release, Nil)
  let assert Ok(Nil) = process.receive(finished, within: handshake_ms)
  let after = schedule(context, id)
  remove(context, id)
  assert list.any(pending, fn(tick) { tick.trigger_id == id })
  assert while_held.loop_status == Some("active")
  assert while_held.next_at == None
  assert after.loop_status == Some("active")
  assert after.next_at == Some(now + interval)
  assert usage_loop.used(database, id) == Ok(11)
  assert process.receive(sent, within: 0) == Error(Nil)
}

pub fn an_unsent_judge_at_the_ceiling_is_recovered_under_its_original_id_test() -> Nil {
  use context <- with_hub
  let database = context.database
  // Obtain the real input for the same condition and evidence. The request's
  // digest binds the reservation to that input even before the first send.
  let #(donor, at, _) = completed_tick(context)
  let input = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(input, request.input)
      Ok(verdict(request, "STOP"))
    })
  trigger_loop.pass(Context(..context, provider: Some(provider)), now: at)
  let assert Ok(input) = process.receive(input, within: 0)
  remove(context, donor)
  let #(id, now, request_id) = completed_tick(context)
  let assert Ok(usage.Done) =
    usage.reserve(
      usage.postgres(database),
      request_id:,
      turn_id: request_id,
      account: context.account,
      period: context.period,
      route: context.model,
      request_digest: models.request_digest(context.route, input),
      price_version:,
      maximum_micro: models.maximum_micro(context.route, input, 0),
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
      shares: [usage_loop.account(id), "person/local"],
    )
  let assert Ok([reservation]) =
    usage.series_reservations(database, [request_id])
  assert reservation.state == "reserved"
  assert usage_loop.used(database, id) == Ok(ceiling)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.request_id)
      Ok(verdict(request, "CONTINUE"))
    })
  let context =
    Context(
      ..context,
      provider: Some(provider),
      clock: identity.clock(fn() { now }),
    )
  trigger_loop.pass(context, now:)
  let after = schedule(context, id)
  remove(context, id)
  assert process.receive(sent, within: 0) == Ok(request_id)
  assert process.receive(sent, within: 0) == Error(Nil)
  assert after.loop_status == Some("active")
  assert after.next_at == Some(now + interval)
  assert usage_loop.used(database, id) == Ok(11)
}
