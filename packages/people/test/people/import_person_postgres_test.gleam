//// An imported person on a real database: known, and let in by nobody.

import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import people
import people/test_database
import person_imports.{Imported}
import pog

const approval = people.ApprovedOnly(first_administrator: None)

const open = people.Everybody(first_administrator: None)

fn add(
  database: pog.Connection,
  subject: String,
  shut_out: Bool,
) -> person_imports.Imported {
  let assert Ok(imported) =
    person_imports.person(
      database,
      issuer: test_database.issuer,
      subject:,
      name: "Ann",
      shut_out:,
    )
  imported
}

fn status(store: people.Store, id: String) -> people.Status {
  let assert Ok(everybody) = people.everybody(store)
  let assert Ok(listed) =
    list.find(everybody, fn(listed) { listed.person.id == id })
  listed.status
}

fn sign_in(
  store: people.Store,
  subject: String,
  door: people.Door,
) -> Result(people.SignedIn, people.Refusal) {
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  test_database.sign_in_at(store, provider, door)
}

pub fn an_import_lets_nobody_in_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let assert Imported(id:, new: True, shut_out: False) =
    add(database, subject, False)
  assert add(database, subject, True)
    == Imported(id:, new: False, shut_out: False)
  assert status(store, id) == people.Waiting
  assert people.is_active(store, person_id: id) == Ok(False)
  // The door decides, as for anybody new, and the id stays.
  assert sign_in(store, subject, approval) == Error(people.AwaitingApproval)
  let assert Ok(signed) = sign_in(store, subject, open)
  assert signed.person.id == id
  assert people.is_active(store, person_id: id) == Ok(True)
}

pub fn who_was_shut_out_stays_out_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let assert Imported(id:, new: True, shut_out: True) =
    add(database, subject, True)
  assert status(store, id) == people.Disabled
  assert sign_in(store, subject, open) == Error(people.PersonDisabled)
  // A later file that does not say so opens nothing.
  assert add(database, subject, False)
    == Imported(id:, new: False, shut_out: True)
}
