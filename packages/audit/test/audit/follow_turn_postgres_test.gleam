//// The follow slice on a real PostgreSQL, through the public file.

import audit
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("follow_pool"), url, 3)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh_turn() -> String {
  "f-" <> int.to_string(int.random(1_000_000_000))
}

fn store(
  database: pog.Connection,
  turn_id: String,
  kind: String,
  record: fn(pog.Connection, audit.Event) -> Result(Nil, storage.Failure),
) -> Nil {
  let assert Ok(Nil) =
    storage.transaction(
      database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        let facts = dict.from_list([#("code", audit.Code(kind))])
        record(transaction, audit.Event(turn_id:, kind:, facts:))
      },
    )
  Nil
}

fn sequences(events: List(audit.Recorded)) -> List(Int) {
  list.map(events, fn(event) { event.sequence })
}

fn upto(count: Int) -> List(Int) {
  int.range(from: 1, to: count + 1, with: [], run: list.prepend)
  |> list.reverse
}

/// Reads until the final event, and waits as a stream does.
fn follow(
  journal: audit.Journal,
  turn_id: String,
  after: Int,
  seen: List(List(audit.Recorded)),
) -> List(audit.Recorded) {
  let assert Ok(page) = audit.events_after(journal, turn_id:, after:)
  let seen = [page.events, ..seen]
  case page.next {
    audit.ReadOn(after:) -> follow(journal, turn_id, after, seen)
    audit.Wait(after:) -> {
      process.sleep(1)
      follow(journal, turn_id, after, seen)
    }
    audit.Ended -> list.reverse(seen) |> list.flatten
  }
}

pub fn a_page_starts_after_the_number_and_ends_at_the_final_event_test() -> Nil {
  use database <- with_db
  let journal = audit.postgres(database)
  let turn_id = fresh_turn()
  assert audit.events_after(journal, turn_id:, after: 0)
    == Error(audit.UnknownTurn)
  store(database, turn_id, "one", audit.record)
  store(database, turn_id, "two", audit.record)
  let assert Ok(stored) = audit.events(database, turn_id)
  assert audit.events_after(journal, turn_id:, after: 0)
    == Ok(audit.Page(stored, audit.Wait(2)))
  let assert [_, second] = stored
  assert audit.events_after(journal, turn_id:, after: 1)
    == Ok(audit.Page([second], audit.Wait(2)))
  assert audit.events_after(journal, turn_id:, after: 2)
    == Ok(audit.Page([], audit.Wait(2)))
  assert audit.events_after(journal, turn_id:, after: 3)
    == Error(audit.UnknownSequence)

  store(database, turn_id, "end", audit.record_final)
  store(database, turn_id, "money", audit.record_late)
  let assert Ok(page) = audit.events_after(journal, turn_id:, after: 2)
  assert #(sequences(page.events), page.next) == #([3], audit.Ended)
  assert audit.events_after(journal, turn_id:, after: 3)
    == Ok(audit.Page([], audit.Ended))
}

pub fn many_events_come_in_pages_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  list.each(upto(230), fn(_) { store(database, turn_id, "step", audit.record) })
  store(database, turn_id, "end", audit.record_final)
  let journal = audit.postgres(database)
  let assert Ok(first) = audit.events_after(journal, turn_id:, after: 0)
  assert first.next == audit.ReadOn(100)
  assert sequences(follow(journal, turn_id, 0, [])) == upto(231)
}

/// A writer that is slow to commit must not let a reader pass its number.
pub fn a_reader_beside_writers_misses_and_repeats_nothing_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  store(database, turn_id, "open", audit.record)
  process.spawn(fn() {
    let done = process.new_subject()
    list.each(upto(4), fn(_) {
      process.spawn(fn() {
        list.each(upto(10), fn(_) {
          store(database, turn_id, "step", fn(transaction, event) {
            let stored = audit.record(transaction, event)
            process.sleep(int.random(3))
            stored
          })
        })
        process.send(done, Nil)
      })
    })
    list.each(upto(4), fn(_) {
      let assert Ok(Nil) = process.receive(done, within: 10_000)
    })
    store(database, turn_id, "end", audit.record_final)
  })
  assert sequences(follow(audit.postgres(database), turn_id, 0, [])) == upto(42)
}

pub fn the_first_event_of_a_turn_stays_the_first_test() -> Nil {
  use database <- with_db
  let journal = audit.postgres(database)
  let turn_id = fresh_turn()
  assert audit.first_event(journal, turn_id:) == Error(audit.UnknownTurn)
  store(database, turn_id, "opened", audit.record)
  let assert Ok(first) = audit.first_event(journal, turn_id:)
  assert #(first.sequence, first.event.kind) == #(1, "opened")
  store(database, turn_id, "end", audit.record_final)
  assert audit.first_event(journal, turn_id:) == Ok(first)
}
