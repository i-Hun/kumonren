//// A hub that stops while a program waits for an answer of the OpenAI API or
//// reads the events of a turn, through a real server.

import ffi
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/drain
import hub/live
import hub/openai_test as openai
import hub/support

pub fn a_stop_waits_for_the_answer_of_the_openai_api_test() -> Nil {
  use database <- support.with_database
  let context = live.personal(database, live.provider(process.new_subject()))
  let open = live.counting()
  let server = live.serve_until_stop(context, open)
  use options <- list.each([[], openai.stream()])
  let text = support.fresh("colour")
  let answers =
    openai.ask(server, support.access_token, [], openai.request(text, options))
  let turn = openai.claimed(context, text, 500)
  let stopped = process.new_subject()
  process.spawn(fn() {
    drain.wait(open, leaving_ms: 0, limit_ms: 60_000)
    process.send(stopped, Nil)
  })
  assert process.receive(stopped, 1500) == Error(Nil)
  openai.finish(server, turn, "Blue.")
  let output = openai.answer(answers)
  assert string.contains(output, "\"content\":\"Blue.\"")
  assert string.contains(output, "\"finish_reason\":\"stop\"")
  assert process.receive(stopped, 3000) == Ok(Nil)
}

/// The turn takes longer than the hub may take to stop.
pub fn a_stop_does_not_wait_for_ever_for_a_stream_test() -> Nil {
  use database <- support.with_database
  let context = live.personal(database, live.provider(process.new_subject()))
  let open = live.counting()
  let server = live.serve_until_stop(context, open)
  let text = support.fresh("colour")
  let answers =
    openai.ask(
      server,
      support.access_token,
      [],
      openai.request(text, openai.stream()),
    )
  let turn = openai.claimed(context, text, 500)
  let began = ffi.monotonic_ms()
  drain.wait(open, leaving_ms: 0, limit_ms: 1000)
  let waited = ffi.monotonic_ms() - began
  assert waited >= 1000 && waited < 5000
  openai.finish(server, turn, "Blue.")
  assert string.contains(openai.answer(answers), "data: [DONE]")
}

/// Its reader goes on at another hub from the last event.
pub fn a_stop_does_not_wait_for_the_events_of_a_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let turn = support.claimed(context, support.fresh("s"))
  let open = live.counting()
  let server = live.serve_until_stop(context, open)
  let read = process.new_subject()
  process.spawn(fn() {
    process.send(
      read,
      live.read(server, turn.id, support.access_token, Some(0), 6),
    )
  })
  process.sleep(1000)
  let began = ffi.monotonic_ms()
  drain.wait(open, leaving_ms: 0, limit_ms: 60_000)
  assert ffi.monotonic_ms() - began < 3000
  let assert Ok(live.Read(status: 200, ended_by: live.Reader, ..)) =
    process.receive(read, 10_000)
  Nil
}
