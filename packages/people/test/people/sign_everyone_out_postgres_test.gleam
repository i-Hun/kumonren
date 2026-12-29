//// Signing everyone out of a restored database, on a real PostgreSQL.

import gleam/erlang/process
import gleam/option.{None, Some}
import people
import people/test_database

pub fn every_session_and_word_of_the_provider_ends_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(person:, cookie:)) =
    test_database.sign_in(store, provider)
  let assert Ok(people.SignedIn(cookie: local, ..)) =
    people.sign_in_local(store)
  assert people.is_active(store, person_id: person.id) == Ok(True)

  let assert Ok(people.SignedOut(sessions:, people: unconfirmed)) =
    people.sign_everyone_out(database)
  assert sessions >= 2
  assert unconfirmed >= 1
  assert people.resume_session(
      store,
      Some(provider),
      cookie:,
      unattended: False,
    )
    == Error(people.NotSignedIn)
  assert people.resume_session(store, None, cookie: local, unattended: False)
    == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  // The local user has no provider that could vouch again.
  assert people.is_active(store, person_id: people.local_user.id) == Ok(True)
}
