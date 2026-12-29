//// The same slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied; without it the test fails.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import pog
import sessions.{type MessageStore, Accepted, Replayed}
import storage

fn with_store(run: fn(MessageStore, pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 10)
  let assert Ok(started) = pog.start(config)
  run(sessions.postgres(started.data), started.data)
}

fn fresh_session() -> String {
  "t-" <> int.to_string(int.random(1_000_000_000))
}

/// Runs every job at the same time and returns all results.
fn at_once(jobs: List(fn() -> result)) -> List(result) {
  let inbox: Subject(result) = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(result) = process.receive(inbox, within: 10_000)
    result
  })
}

pub fn messages_are_numbered_and_replayed_test() -> Nil {
  use store, _ <- with_store
  let id = fresh_session()
  let accept = fn(key, text) {
    sessions.accept_message(
      store,
      session_id: id,
      request_key: key,
      text:,
      sandbox_name: "local",
    )
  }
  assert accept("a", "one") == Ok(Accepted(1))
  assert accept("b", "two") == Ok(Accepted(2))
  assert accept("a", "one") == Ok(Replayed(1))
  assert accept("a", "changed") == Error(sessions.RequestKeyReused)
}

pub fn equal_requests_at_once_store_one_message_test() -> Nil {
  use store, _ <- with_store
  let id = fresh_session()
  let job = fn() {
    sessions.accept_message(
      store,
      session_id: id,
      request_key: "same",
      text: "one",
      sandbox_name: "local",
    )
  }
  let results = at_once(list.repeat(job, 20))
  assert list.count(results, fn(result) { result == Ok(Accepted(1)) }) == 1
  assert list.count(results, fn(result) { result == Ok(Replayed(1)) }) == 19
}

pub fn different_requests_at_once_get_different_numbers_test() -> Nil {
  use store, _ <- with_store
  let id = fresh_session()
  let numbers = int.range(from: 1, to: 21, with: [], run: list.prepend)
  let jobs =
    list.map(numbers, fn(number) {
      fn() {
        let assert Ok(Accepted(sequence:)) =
          sessions.accept_message(
            store,
            session_id: id,
            request_key: int.to_string(number),
            text: "text",
            sandbox_name: "local",
          )
        sequence
      }
    })
  assert list.sort(at_once(jobs), int.compare) == list.reverse(numbers)
}
