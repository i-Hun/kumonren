import ffi
import gleam/bit_array
import gleam/erlang/process
import gleam/int
import gleam/json
import hub/context.{type Context}
import hub/live
import hub/support
import hub/turn_signals
import sessions

const path = "/internal/v1/turns/signals"

fn hub() -> Context {
  support.without_database(support.access_token, fn(_, _, _, _) {
    Error(sessions.TryAgain)
  })
}

fn cursors(work: String, stop: String) -> List(#(String, json.Json)) {
  [#("work", json.string(work)), #("stop", json.string(stop))]
}

pub fn only_the_engine_can_wait_for_changes_test() -> Nil {
  let context = hub()
  let user = support.post(path, support.access_token, "", cursors("", ""))
  assert support.send(context, user) == #(401, "{\"error\":\"unauthorized\"}")
  let malformed = support.post(path, support.engine_token, "", [])
  assert support.send(context, malformed).0 == 422
  let down = support.post(path, support.engine_token, "", cursors("", ""))
  assert support.send(context, down).0 == 503
}

fn poll(context: Context, work: String, stop: String) -> #(String, String) {
  let request =
    support.post(path, support.engine_token, "", cursors(work, stop))
  let assert #(200, body) = support.send(context, request)
  let work = support.text_of(body, "work")
  let stop = support.text_of(body, "stop")
  // The wire has no turn identifiers or facts, even with an engine credential.
  assert body == json.to_string(json.object(cursors(work, stop)))
  #(work, stop)
}

pub fn changes_between_polls_and_during_a_poll_reach_every_engine_test() -> Nil {
  let context = hub()
  let assert Ok(_) = turn_signals.start(context.signals, wait_ms: 3000)
  let #(work, stop) = poll(context, "", "")
  assert work != "" && stop != ""
  // Both engines are away when the work arrives.
  turn_signals.changed(context.signals, turn_signals.Work)
  let #(next, same) = poll(context, work, stop)
  assert next != work && same == stop
  assert poll(context, work, stop) == #(next, stop)
  let answers = process.new_subject()
  let arm = fn() {
    process.spawn(fn() { process.send(answers, poll(context, next, stop)) })
  }
  arm()
  arm()
  assert process.receive(answers, within: 50) == Error(Nil)
  turn_signals.changed(context.signals, turn_signals.Stop)
  let assert Ok(#(current, changed)) = process.receive(answers, within: 500)
  assert current == next && changed != stop
  assert process.receive(answers, within: 500) == Ok(#(next, changed))
}

pub fn one_poll_overflows_and_a_change_frees_all_256_slots_test() -> Nil {
  let context = hub()
  let assert Ok(_) = turn_signals.start(context.signals, wait_ms: 10_000)
  let #(work, stop) = poll(context, "", "")
  let next = fill_and_wake(context, work, stop)
  let _ = fill_and_wake(context, next, stop)
  Nil
}

fn fill_and_wake(context: Context, work: String, stop: String) -> String {
  // Any engine can arrive last, so collect all replies in one inbox.
  let answers = process.new_subject()
  int.range(0, 257, Nil, fn(_, _) {
    process.spawn(fn() { process.send(answers, poll(context, work, stop)) })
    Nil
  })
  assert process.receive(answers, within: 2000) == Ok(#(work, stop))
  assert process.receive(answers, within: 50) == Error(Nil)
  turn_signals.changed(context.signals, turn_signals.Work)
  let assert Ok(#(next, same)) = process.receive(answers, within: 2000)
  assert next != work && same == stop
  int.range(1, 256, Nil, fn(_, _) {
    assert process.receive(answers, within: 2000) == Ok(#(next, stop))
    Nil
  })
  next
}

pub fn timeout_repeats_the_cursor_but_restart_invalidates_both_test() -> Nil {
  let context = hub()
  let assert Ok(actor) = turn_signals.start(context.signals, wait_ms: 25)
  let #(work, stop) = poll(context, "", "")
  assert poll(context, work, stop) == #(work, stop)
  let monitor = process.monitor(actor.pid)
  process.unlink(actor.pid)
  process.kill(actor.pid)
  let assert Ok(Nil) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(1000)
  let assert Ok(_) = turn_signals.start(context.signals, wait_ms: 3000)
  let #(next, changed) = poll(context, work, stop)
  assert next != work && changed != stop
}

pub fn real_long_polls_can_rearm_on_their_own_http_profile_test() -> Nil {
  let context = hub()
  let assert Ok(_) = turn_signals.start(context.signals, wait_ms: 20)
  let url = live.serve(context) <> path
  let post = fn(body) {
    let assert Ok(#(200, _, reply)) =
      ffi.http_wait(
        url:,
        headers: [
          #("authorization", "Bearer " <> support.engine_token),
          #("connection", "close"),
        ],
        content_type: "application/json",
        body:,
        timeout_ms: 2000,
      )
    reply
  }
  let first = post(<<"{\"work\":\"\",\"stop\":\"\"}":utf8>>)
  assert post(first) == first
  turn_signals.changed(context.signals, turn_signals.Stop)
  let assert Ok(before) = bit_array.to_string(first)
  let assert Ok(after) = bit_array.to_string(post(first))
  assert support.text_of(before, "stop") != support.text_of(after, "stop")
}

/// Each request of an engine may meet another hub, and both hear each change.
pub fn an_engine_can_wait_at_two_hubs_in_turn_test() -> Nil {
  let first = hub()
  let second = hub()
  let assert Ok(_) = turn_signals.start(first.signals, wait_ms: 100)
  let assert Ok(_) = turn_signals.start(second.signals, wait_ms: 100)
  let #(work, stop) = poll(first, "", "")
  // Nothing is known of what happened at the second hub before.
  let #(both, stops) = poll(second, work, stop)
  assert both != work && stops != stop
  assert poll(first, both, stops) == #(both, stops)
  assert poll(second, both, stops) == #(both, stops)
  turn_signals.changed(first.signals, turn_signals.Work)
  turn_signals.changed(second.signals, turn_signals.Work)
  let #(next, same) = poll(first, both, stops)
  assert next != both && same == stops
  let #(after, _) = poll(second, next, stops)
  assert after != next
  assert poll(first, after, stops) == #(after, stops)
}

/// Upgrades leave the cursor no longer than eight hubs, and it fits the limit of
/// the request.
pub fn a_cursor_forgets_the_hubs_of_old_upgrades_test() -> Nil {
  let seen =
    int.range(0, 20, #("", ""), fn(seen, _) {
      let next = hub()
      let assert Ok(_) = turn_signals.start(next.signals, wait_ms: 100)
      poll(next, seen.0, seen.1)
    })
  let again = hub()
  let assert Ok(_) = turn_signals.start(again.signals, wait_ms: 100)
  let seen = poll(again, seen.0, seen.1)
  assert poll(again, seen.0, seen.1) == seen
}
