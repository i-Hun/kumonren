//// A person whom a company directory names, on a real PostgreSQL.

import audit
import gleam/erlang/process
import gleam/option
import people.{Expected, LetIn, ShutOut, Waits}
import people/test_database
import pog

fn expect(connection: pog.Connection, subject: String) -> people.Expected {
  let assert Ok(expected) =
    people.expect(
      connection,
      issuer: test_database.issuer,
      subject:,
      name: "Grace",
    )
  expected
}

pub fn a_person_is_written_once_and_let_in_before_they_sign_in_test() -> Nil {
  use connection <- test_database.with_db
  let store = people.postgres(connection)
  let subject = test_database.fresh()
  let first = expect(connection, subject)
  assert first.admission == LetIn
  assert expect(connection, subject) == first
  assert people.is_active(store, person_id: first.person_id) == Ok(False)

  // With an approval needed they still get in, as the same person.
  let door = people.ApprovedOnly(first_administrator: option.None)
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in_at(store, provider, door)
  assert person.id == first.person_id

  let assert Ok(Nil) =
    people.disable(store, person_id: person.id, by: audit.Installation)
  assert expect(connection, subject) == Expected(person.id, ShutOut)
  assert test_database.sign_in(store, provider) == Error(people.PersonDisabled)
}

pub fn a_person_who_asked_to_come_in_waits_test() -> Nil {
  use connection <- test_database.with_db
  let store = people.postgres(connection)
  let subject = test_database.fresh()
  let door = people.ApprovedOnly(first_administrator: option.None)
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  assert test_database.sign_in_at(store, provider, door)
    == Error(people.AwaitingApproval)
  assert expect(connection, subject).admission == Waits
}
