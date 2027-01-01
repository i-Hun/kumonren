//// A conversation loop uses the real trigger scheduler and inbox.

import autonomy_store
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/autonomy
import hub/context.{type Context, Context}
import hub/send_support
import hub/support.{type Turn, Turn}
import hub/trigger_loop
import models
import person_autonomy
import session_erasure
import session_queue
import sessions
import storage
import triggers
import wisp/simulate

fn with_hub(run: fn(Context, String, Turn) -> Nil) -> Nil {
  use database <- support.with_database
  let context = Context(..support.hub(database, None), autonomy: autonomy.Full)
  support.drain(context)
  let session = support.fresh("repeat")
  let opening = support.claimed(context, session)
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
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
  run(context, session, opening)
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

fn start(
  context: Context,
  session: String,
  turn: Turn,
  settings: List(#(String, json.Json)),
) -> #(String, Turn) {
  let fields = [
    #("action", json.string("add")),
    #("name", json.string(support.fresh("repeat"))),
    #("prompt", json.string("Check the order")),
    #("loop", json.object(settings)),
  ]
  let schedule = fn(turn: Turn) {
    support.call(context, turn, turn.token, "send", "send", [
      #("call_id", json.string("schedule-loop")),
      #("tool", json.string("schedule")),
      #("arguments", json.string(json.to_string(json.object(fields)))),
    ])
  }
  assert schedule(turn) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let resumed = send_support.resume(context, session)
  let assert "scheduled, id: " <> id = send_support.content(schedule(resumed))
  #(id, resumed)
}

fn fixed(ticks: Int) -> List(#(String, json.Json)) {
  [
    #("max_ticks", json.int(ticks)),
    #("spend_micro", json.int(10_000_000)),
    #("interval_seconds", json.int(5)),
  ]
}

fn entries(context: Context, session_id: String) -> List(sessions.Entry) {
  let assert Ok(messages) = sessions.read_session(context.turns, session_id:)
  messages
}

fn scheduled(context: Context, id: String) -> triggers.Trigger {
  let assert Ok(schedules) = triggers.of_person(context.database, "local")
  let assert Ok(found) = list.find(schedules, fn(one) { one.id == id })
  found
}

fn claim(context: Context, message: sessions.Entry) -> Turn {
  let #(claim_key, body) = support.claim_until(context, message.text, 100)
  Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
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

pub fn a_loop_repeats_only_after_its_exact_tick_and_waits_for_its_last_result_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(2))
  let first = now() + 2
  trigger_loop.pass(context, now: first)
  let assert [_, tick] = entries(context, session)
  assert tick.turn == None
  // The unrelated opening completes; the queued tick itself has not finished.
  finish(context, opening, "Initial message, not a loop result")
  trigger_loop.pass(context, now: first + 20)
  let assert [_, tick] = entries(context, session)
  let turn = claim(context, tick)
  finish(context, turn, "In transit")
  trigger_loop.pass(context, now: first + 21)
  trigger_loop.pass(context, now: first + 25)
  assert list.length(entries(context, session)) == 2
  trigger_loop.pass(context, now: first + 26)
  let assert [_, _, last] = entries(context, session)
  trigger_loop.pass(context, now: first + 50)
  assert list.length(entries(context, session)) == 3
  assert scheduled(context, id).loop_status == Some("active")
  let turn = claim(context, last)
  finish(context, turn, "Delivered")
  trigger_loop.pass(context, now: first + 51)
  trigger_loop.pass(context, now: first + 100)
  assert list.length(entries(context, session)) == 3
  assert scheduled(context, id).loop_status == Some("repeat_limit")
  let assert Ok([_, _]) =
    triggers.history(context.database, person_id: "local", id:)
  Nil
}

pub fn loss_of_the_admission_response_does_not_duplicate_or_strand_the_tick_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(2))
  finish(context, opening, "Initial answer")
  let lost =
    Context(
      ..context,
      accept_with_choice: fn(session, key, text, sandbox, choice) {
        let assert Ok(sessions.Accepted(_)) =
          context.accept_with_choice(session, key, text, sandbox, choice)
        Error(sessions.TryAgain)
      },
    )
  let at = now() + 2
  trigger_loop.pass(lost, now: at)
  let restarted = support.hub(context.database, None)
  trigger_loop.pass(restarted, now: at + 20)
  let assert [_, tick] = entries(restarted, session)
  finish(restarted, claim(restarted, tick), "First tick survived restart")
  trigger_loop.pass(restarted, now: at + 21)
  trigger_loop.pass(restarted, now: at + 26)
  let assert [_, _, last] = entries(restarted, session)
  finish(restarted, claim(restarted, last), "Last tick")
  trigger_loop.pass(restarted, now: at + 27)
  assert scheduled(restarted, id).loop_status == Some("repeat_limit")
}

pub fn a_stale_sender_cannot_admit_a_tick_after_removal_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(2))
  finish(context, opening, "Initial answer")
  let raced =
    Context(
      ..context,
      accept_with_choice: fn(session, key, text, sandbox, choice) {
        assert triggers.remove(context.database, person_id: "local", id:)
          == Ok(True)
        let accepted =
          context.accept_with_choice(session, key, text, sandbox, choice)
        assert accepted == Error(sessions.TurnStopped)
        accepted
      },
    )
  let at = now() + 2
  trigger_loop.pass(raced, now: at)
  trigger_loop.pass(context, now: at + 100)
  assert list.length(entries(context, session)) == 1
  let assert Ok([run]) =
    triggers.history(context.database, person_id: "local", id:)
  assert run.outcome == Some(triggers.Refused("stopped"))
}

pub fn removal_stops_recurrence_without_rolling_back_an_admitted_tick_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(2))
  finish(context, opening, "Initial answer")
  let at = now() + 2
  trigger_loop.pass(context, now: at)
  let assert [_, tick] = entries(context, session)
  let turn = claim(context, tick)
  assert triggers.remove(context.database, person_id: "local", id:) == Ok(True)
  finish(context, turn, "The already admitted turn can finish")
  trigger_loop.pass(context, now: at + 20)
  trigger_loop.pass(context, now: at + 100)
  let assert [_, last] = entries(context, session)
  let assert Some(sessions.Turn(state: sessions.Done(_, _), ..)) = last.turn
  assert last.sequence == tick.sequence
}

pub fn adaptive_intervals_double_to_the_ceiling_and_reset_on_change_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) =
    start(context, session, opening, [
      #("max_ticks", json.int(7)),
      #("spend_micro", json.int(10_000_000)),
      #("min_seconds", json.int(4)),
      #("max_seconds", json.int(10)),
    ])
  finish(context, opening, "Initial answer")
  let at = now() + 2
  let cycle = fn(at, count, reply, interval) {
    trigger_loop.pass(context, now: at)
    let all = entries(context, session)
    assert list.length(all) == count
    let assert Ok(tick) = list.last(all)
    finish(context, claim(context, tick), reply)
    trigger_loop.pass(context, now: at + 1)
    let next = at + 1 + interval
    assert scheduled(context, id).next_at == Some(next)
    trigger_loop.pass(context, now: next - 1)
    assert list.length(entries(context, session)) == count
    next
  }
  let at = cycle(at, 2, "No news", 4)
  let at = cycle(at, 3, "No news", 8)
  let at = cycle(at, 4, "No news", 10)
  let at = cycle(at, 5, "No news", 10)
  let _ = cycle(at, 6, "New result", 4)
  assert triggers.remove(context.database, person_id: "local", id:) == Ok(True)
  Nil
}

fn judged(
  answer: fn(models.Request) -> Result(models.Answer, models.Interrupted),
  reason: String,
) -> Nil {
  use context, session, opening <- with_hub
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.request_id)
      answer(request)
    })
  let context = Context(..context, provider: Some(provider))
  let #(id, opening) =
    start(context, session, opening, [
      #("stop_condition", json.string("The order is delivered")),
      ..fixed(3)
    ])
  finish(context, opening, "Unrelated result")
  let at = now() + 2
  trigger_loop.pass(context, now: at)
  let assert [_, tick] = entries(context, session)
  let turn = claim(context, tick)
  finish(context, turn, "Reply text is evidence, not a verdict.")
  trigger_loop.pass(context, now: at + 1)
  trigger_loop.pass(context, now: at + 100)
  assert process.receive(sent, within: 0) == Ok("loop-judge-" <> turn.id)
  assert process.receive(sent, within: 0) == Error(Nil)
  assert list.length(entries(context, session)) == 2
  assert scheduled(context, id).loop_status == Some(reason)
}

fn verdict(
  output: String,
  request: models.Request,
) -> Result(models.Answer, models.Interrupted) {
  Ok(models.Answer(
    model: request.route,
    output:,
    input_tokens: 100,
    output_tokens: 10,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  ))
}

pub fn the_no_tools_judge_stops_the_loop_on_a_trusted_verdict_test() -> Nil {
  judged(
    verdict("{\"content\":\"STOP\",\"tool_calls\":[]}", _),
    "condition_met",
  )
}

pub fn a_malformed_verdict_is_terminal_not_another_tick_test() -> Nil {
  judged(
    verdict("{\"content\":\"STOP because I said so\",\"tool_calls\":[]}", _),
    "judge_unreadable",
  )
}

pub fn a_provider_failure_does_not_retry_the_judge_or_rearm_test() -> Nil {
  judged(
    fn(_) { Error(models.Interrupted(models.Lost("test_lost"))) },
    "judge_provider_failed",
  )
}

pub fn a_lost_conversation_ends_the_loop_without_recreating_it_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(3))
  finish(context, opening, "Initial answer")
  let assert Ok(_) = session_erasure.erase(context.database, [session])
  let at = now() + 2
  trigger_loop.pass(context, now: at)
  trigger_loop.pass(context, now: at + 100)
  assert scheduled(context, id).loop_status == Some("conversation_gone")
  assert scheduled(context, id).next_at == None
  let assert Ok([run]) =
    triggers.history(context.database, person_id: "local", id:)
  assert run.outcome == Some(triggers.Refused("conversation_gone"))
}

pub fn a_failed_last_tick_keeps_the_failure_reason_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(1))
  finish(context, opening, "Initial answer")
  let at = now() + 2
  trigger_loop.pass(context, now: at)
  let assert [_, tick] = entries(context, session)
  let turn = claim(context, tick)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "fail", [
      #("code", json.string("test_failed")),
    ])
  trigger_loop.pass(context, now: at + 1)
  trigger_loop.pass(context, now: at + 100)
  assert list.length(entries(context, session)) == 2
  assert scheduled(context, id).loop_status == Some("tick_failed")
}

pub fn withdrawal_of_the_exact_queued_message_stops_the_loop_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(2))
  let at = now() + 2
  trigger_loop.pass(context, now: at)
  let assert [_, queued] = entries(context, session)
  assert session_queue.cancel(context.database, session, queued.sequence)
    == Ok(Nil)
  finish(context, opening, "Unrelated answer")
  trigger_loop.pass(context, now: at + 1)
  trigger_loop.pass(context, now: at + 100)
  assert list.length(entries(context, session)) == 2
  assert scheduled(context, id).loop_status == Some("message_cancelled")
}

pub fn the_list_of_schedules_says_how_a_loop_stands_test() -> Nil {
  use context, session, opening <- with_hub
  let #(id, opening) = start(context, session, opening, fixed(2))
  let listed = fn() {
    let assert #(200, body) =
      simulate.request(http.Get, "/api/v1/triggers")
      |> simulate.header("authorization", "Bearer " <> support.access_token)
      |> support.send(context, _)
    let entry = {
      use id <- decode.field("id", decode.string)
      use loop <- decode.optional_field("loop", "", decode.string)
      decode.success(#(id, loop))
    }
    let assert Ok(found) =
      json.parse(body, decode.at(["triggers"], decode.list(entry)))
    list.key_find(found, id)
  }
  assert listed() == Ok("active")
  finish(context, opening, "Initial message")
  trigger_loop.pass(context, now: now() + 2)
  let assert [_, tick] = entries(context, session)
  let turn = claim(context, tick)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "fail", [
      #("code", json.string("model_error")),
    ])
  trigger_loop.pass(context, now: now() + 20)
  assert listed() == Ok("tick_failed")
}
