//// The module through its public file on a real PostgreSQL with every
//// migration applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import instructions.{Changed, Version}
import instructions/write/postgres as write_postgres
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 2)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh_person() -> String {
  "person-" <> int.to_string(int.random(1_000_000_000))
}

pub fn every_change_is_a_version_that_stays_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  assert instructions.recent(database, person) == Ok([])
  let assert Ok(Nil) =
    instructions.write(database, person:, text: "One.", seen: 0)
  let assert Ok(Nil) =
    instructions.write(database, person:, text: "Two.", seen: 1)
  let assert Ok(Nil) = instructions.write(database, person:, text: "", seen: 2)
  let assert Ok([third, second, first]) = instructions.recent(database, person)
  assert [third.number, second.number, first.number] == [3, 2, 1]
  assert [third.text, second.text, first.text] == ["", "Two.", "One."]
  assert instructions.version(database, person:, number: 1) == Ok(Some(first))
  assert instructions.version(database, person:, number: 4) == Ok(None)
  assert instructions.recent(database, fresh_person()) == Ok([])
}

pub fn a_new_text_is_trimmed_and_becomes_the_next_version_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  assert instructions.write(database, person:, text: "Old.", seen: 0) == Ok(Nil)
  assert instructions.write(database, person:, text: " New.\n", seen: 1)
    == Ok(Nil)
  let assert Ok([newest, old]) = instructions.recent(database, person)
  assert #(newest.number, newest.text) == #(2, "New.")
  assert #(old.number, old.text) == #(1, "Old.")
  assert instructions.write(database, person:, text: " New.\n", seen: 1)
    == Ok(Nil)
  assert instructions.write(database, person:, text: "Mine.", seen: 1)
    == Error(Changed)
  assert instructions.recent(database, person) == Ok([newest, old])
}

pub fn reviewed_write_does_not_adopt_newer_equal_text_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  assert instructions.current_number(database, person:) == Ok(0)
  assert instructions.write_reviewed(
      database,
      person:,
      text: " New.\n",
      seen: 0,
    )
    == Ok(1)
  assert instructions.current_number(database, person:) == Ok(1)
  assert instructions.write_reviewed(database, person:, text: "New.", seen: 0)
    == Error(Changed)
  assert instructions.write_reviewed(database, person:, text: "New.", seen: 1)
    == Ok(1)
}

pub fn the_longest_text_fits_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  let text = string.repeat("я", instructions.max_characters)
  assert instructions.write(database, person:, text:, seen: 0) == Ok(Nil)
  let assert Ok([version]) = instructions.recent(database, person)
  assert version.text == text
}

pub fn a_taken_number_does_not_overwrite_the_winner_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  assert write_postgres.add(database, person, 1, "First.")
    == Ok(write_postgres.Added)
  assert write_postgres.add(database, person, 1, "Second.")
    == Ok(write_postgres.Taken)
  let assert Ok([version]) = instructions.recent(database, person)
  assert #(version.number, version.text) == #(1, "First.")
}

pub fn a_moment_has_the_version_of_then_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  let assert Ok(Nil) =
    instructions.write(database, person:, text: "One.", seen: 0)
  let assert Ok([Version(written_at: first, ..)]) =
    instructions.recent(database, person)
  let assert Ok(Nil) =
    instructions.write(database, person:, text: "Two.", seen: 1)
  let assert Ok(Some(then)) =
    instructions.in_use_at(database, person:, moment: first)
  assert then.text == "One."
  let before = timestamp.add(first, duration.seconds(-1))
  assert instructions.in_use_at(database, person:, moment: before) == Ok(None)
}

pub fn of_two_writers_who_saw_the_same_one_wins_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  let answers = process.new_subject()
  list.each(["Left.", "Right."], fn(text) {
    process.spawn(fn() {
      process.send(
        answers,
        instructions.write(database, person:, text:, seen: 0),
      )
    })
  })
  let assert Ok(one) = process.receive(answers, 5000)
  let assert Ok(other) = process.receive(answers, 5000)
  assert list.sort([string.inspect(one), string.inspect(other)], string.compare)
    == list.sort(
      [string.inspect(Ok(Nil)), string.inspect(Error(Changed))],
      string.compare,
    )
  let assert Ok([_]) = instructions.recent(database, person)
  Nil
}

pub fn erasure_deletes_the_versions_of_one_person_test() -> Nil {
  use database <- with_db
  let person = fresh_person()
  let other = fresh_person()
  let assert Ok(Nil) =
    instructions.write(database, person:, text: "Mine.", seen: 0)
  let assert Ok(Nil) =
    instructions.write(database, person: other, text: "Theirs.", seen: 0)
  assert instructions.erase(database, person:) == Ok(Nil)
  assert instructions.recent(database, person:) == Ok([])
  let assert Ok([_]) = instructions.recent(database, other)
  Nil
}
