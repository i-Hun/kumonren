//// A person whom a company directory names, on a real PostgreSQL.

import audit
import gleam/erlang/process
import gleam/option
import people.{Expected, LetIn, ShutOut, Waits}
import people/db
import pog

fn expect(connection: pog.Connection, subject: String) -> people.Expected {
  let assert Ok(expected) =
    people.expect(connection, issuer: db.issuer, subject:, name: "Grace")
  expected
}

pub fn a_person_is_written_once_and_let_in_before_they_sign_in_test() -> Nil {
  use connection <- db.with_db
  let store = people.postgres(connection)
  let subject = db.fresh()
  let first = expect(connection, subject)
  assert first.admission == LetIn
  assert expect(connection, subject) == first
  assert people.is_active(store, person_id: first.person_id) == Ok(False)

  // With an approval needed they still get in, as the same person.
  let door = people.ApprovedOnly(first_administrator: option.None)
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(people.SignedIn(person:, ..)) =
    db.sign_in_at(store, provider, door)
  assert person.id == first.person_id

  let assert Ok(Nil) =
    people.disable(store, person_id: person.id, by: audit.Installation)
  assert expect(connection, subject) == Expected(person.id, ShutOut)
  assert db.sign_in(store, provider) == Error(people.PersonDisabled)
}

pub fn a_person_who_asked_to_come_in_waits_test() -> Nil {
  use connection <- db.with_db
  let store = people.postgres(connection)
  let subject = db.fresh()
  let door = people.ApprovedOnly(first_administrator: option.None)
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  assert db.sign_in_at(store, provider, door) == Error(people.AwaitingApproval)
  assert expect(connection, subject).admission == Waits
}
