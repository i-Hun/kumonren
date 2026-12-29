//// A controlled connection: the last LISTEN can wait while a turn changes.

import ffi
import gleam/erlang/process.{type Pid, type Subject}
import gleam/erlang/reference.{type Reference}
import hub/turn_listener

type Event {
  Opened(Pid, Subject(ffi.Notification))
  Listen(String, Subject(Result(Reference, ffi.NotificationFailure)))
  Work
  Stop
  Journal
}

fn next(events: Subject(Event)) -> Event {
  let assert Ok(event) = process.receive(events, 1000)
  event
}

fn start(events: Subject(Event)) -> Pid {
  let open = fn() {
    let pid = process.spawn(process.sleep_forever)
    let inbox = process.new_subject()
    process.send(events, Opened(pid, inbox))
    let listen = fn(channel) {
      process.call_forever(events, Listen(channel, _))
    }
    let selector = process.new_selector() |> process.select(inbox)
    Ok(turn_listener.Connection(pid, listen, selector))
  }
  let assert Ok(started) =
    turn_listener.start(
      open,
      fn() { process.send(events, Work) },
      fn() { process.send(events, Stop) },
      fn() { process.send(events, Journal) },
    )
  started.pid
}

/// Reading before the last LISTEN could miss a change made just then.
fn subscribe(events: Subject(Event)) -> Pid {
  let assert Opened(pid, inbox) = next(events)
  let assert Listen("kumonren_work", work) = next(events)
  let work_ref = reference.new()
  process.send(work, Ok(work_ref))
  let assert Listen("kumonren_stop", stop) = next(events)
  let stop_ref = reference.new()
  process.send(stop, Ok(stop_ref))
  let assert Listen("kumonren_journal", journal) = next(events)
  assert process.receive(events, 0) == Error(Nil)
  // Hints from another subscription or with content are not instructions.
  let hint = fn(ref, bytes) {
    process.send(inbox, ffi.notification(pid, ref, "kumonren_work", bytes))
  }
  hint(reference.new(), <<>>)
  hint(work_ref, <<1>>)
  // This one arrived while the last LISTEN was in progress.
  process.send(inbox, ffi.notification(pid, stop_ref, "kumonren_stop", <<>>))
  process.send(journal, Ok(reference.new()))
  assert next(events) == Work
  assert next(events) == Stop
  assert next(events) == Journal
  assert next(events) == Stop
  hint(work_ref, <<>>)
  assert next(events) == Work
  pid
}

pub fn a_disconnect_restores_all_subscriptions_before_reading_again_test() -> Nil {
  let events = process.new_subject()
  let listener = start(events)
  let first = subscribe(events)
  process.kill(first)
  let second = subscribe(events)
  assert second != first
  assert process.is_alive(listener)
  process.send_exit(listener)
  wait_for_exit(second)
  wait_for_exit(listener)
}

fn wait_for_exit(pid: Pid) -> Nil {
  let assert Ok(Nil) =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(pid), fn(_) { Nil })
    |> process.selector_receive(1000)
  Nil
}

pub fn losing_a_session_during_listen_never_wakes_a_partial_set_test() -> Nil {
  let events = process.new_subject()
  let listener = start(events)
  let assert Opened(pid, _) = next(events)
  let assert Listen("kumonren_work", work) = next(events)
  process.send(work, Ok(reference.new()))
  let assert Listen("kumonren_stop", stop) = next(events)
  process.kill(pid)
  wait_for_exit(pid)
  // The real call to the lost process must return a failure, not exit.
  let failure = ffi.listen(pid, "kumonren_stop")
  let assert Error(_) = failure
  process.send(stop, failure)
  assert process.receive(events, 50) == Error(Nil)
  let second = subscribe(events)
  assert second != pid
  process.send_exit(listener)
  wait_for_exit(second)
}
