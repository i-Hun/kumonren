//// An open event stream over real HTTP and its watcher.

import audit
import ffi
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import hub/context.{type Context}
import hub/live
import hub/support.{type Turn}
import hub/turn_events/watcher.{type Reader, News, Watch, Watched}

fn with_turn(run: fn(Context, Turn) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  run(context, support.claimed(context, support.fresh("s")))
}

fn read(
  hub: String,
  turn: Turn,
  after: Int,
  seconds: Int,
) -> Subject(live.Read) {
  let reads = process.new_subject()
  process.spawn(fn() {
    process.send(
      reads,
      live.read(hub, turn.id, support.access_token, Some(after), seconds),
    )
  })
  reads
}

fn record(context: Context, turn: Turn) -> Nil {
  let event = audit.Event(turn.id, "step", dict.new())
  let assert Ok(Nil) = audit.record(context.database, event)
  Nil
}

fn last(context: Context, turn: Turn) -> Int {
  let assert Ok([position]) = audit.positions(context.database, [turn.id])
  position.last_sequence
}

/// This test is the watcher: it gets what the streams register.
fn watching(context: Context) -> Subject(watcher.Message) {
  let assert Ok(Nil) = process.register(process.self(), context.watcher)
  process.named_subject(context.watcher)
}

fn registered(messages: Subject(watcher.Message), within: Int) -> Reader {
  let assert Ok(Watch(reader)) = process.receive(messages, within)
  reader
}

/// Confirms every registration for some time and returns the last one.
fn confirm(
  messages: Subject(watcher.Message),
  last: Reader,
  times: Int,
) -> Reader {
  last.hear(Watched)
  case times {
    0 -> last
    _ -> confirm(messages, registered(messages, 5000), times - 1)
  }
}

pub fn a_waiting_stream_reads_only_when_it_is_woken_test() -> Nil {
  use context, turn <- with_turn
  let messages = watching(context)
  let after = last(context, turn)
  let read = read(live.serve(context), turn, after, 9)
  let reader = registered(messages, 5000)
  assert #(reader.turn_id, reader.after) == #(turn.id, after)
  record(context, turn)
  // It still stands where it stood, though the journal went on.
  let reader = confirm(messages, reader, 2)
  assert reader.after == after
  reader.hear(News)
  let reader = registered(messages, 1000)
  assert reader.after == after + 1
  let _ = confirm(messages, reader, 0)
  let assert Ok(live.Read(events: [event], ended_by: live.Reader, ..)) =
    process.receive(read, 15_000)
  assert event.id == after + 1
  let assert Ok(_) = process.unregister(context.watcher)
  Nil
}

pub fn a_stream_with_a_silent_watcher_reads_by_itself_test() -> Nil {
  use context, turn <- with_turn
  let messages = watching(context)
  let after = last(context, turn)
  let read = read(live.serve(context), turn, after, 6)
  let _ = registered(messages, 5000)
  record(context, turn)
  let assert Ok(live.Read(events: [event], ..)) = process.receive(read, 12_000)
  assert event.id == after + 1
  let assert Ok(_) = process.unregister(context.watcher)
  Nil
}

/// More than a thousand people may wait for their turns at once.
pub fn a_waiting_stream_holds_little_memory_test() -> Nil {
  use context, turn <- with_turn
  let messages = watching(context)
  // From the first event: the stream has read and sent a page.
  let read = read(live.serve(context), turn, 0, 3)
  let reader = registered(messages, 5000)
  let assert Ok(bytes) = ffi.memory_of(reader.stream)
  assert bytes < 30_000
  let _ = confirm(messages, reader, 0)
  let assert Ok(live.Read(ended_by: live.Reader, ..)) =
    process.receive(read, 10_000)
  let assert Ok(_) = process.unregister(context.watcher)
  Nil
}

/// Nothing is written while the turn waits, so no write can fail.
pub fn a_silent_stream_ends_when_its_client_leaves_test() -> Nil {
  use context, turn <- with_turn
  let messages = watching(context)
  let read = read(live.serve(context), turn, last(context, turn), 3)
  let reader = registered(messages, 5000)
  let monitor = process.monitor(reader.stream)
  let _ = confirm(messages, reader, 1)
  let ended = fn(within) {
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(within)
  }
  assert ended(0) == Error(Nil)
  let assert Ok(live.Read(events: [], ended_by: live.Reader, ..)) =
    process.receive(read, 10_000)
  assert ended(3000) == Ok(Nil)
  let assert Ok(_) = process.unregister(context.watcher)
  Nil
}

pub fn the_watcher_of_the_hub_wakes_every_reader_of_a_turn_test() -> Nil {
  use context, turn <- with_turn
  let hub = live.serve(context)
  let after = last(context, turn)
  let reads = [read(hub, turn, after, 4), read(hub, turn, after, 4)]
  process.sleep(1000)
  record(context, turn)
  record(context, turn)
  use read <- list.each(reads)
  let assert Ok(live.Read(events:, ..)) = process.receive(read, 10_000)
  assert list.map(events, fn(event) { event.id })
    == list.map([1, 2], int.add(after, _))
}

/// It is started again by its supervisor and knows nobody.
pub fn a_new_watcher_gets_the_open_streams_back_test() -> Nil {
  use context, turn <- with_turn
  let hub = live.serve(context)
  let after = last(context, turn)
  let read = read(hub, turn, after, 8)
  process.sleep(1000)
  let assert Ok(old) = process.named(context.watcher)
  process.unlink(old)
  process.kill(old)
  process.sleep(100)
  live.watch(context)
  record(context, turn)
  let assert Ok(live.Read(events: [event], ..)) = process.receive(read, 15_000)
  assert event.id == after + 1
}
