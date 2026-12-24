//// Signing everyone out of a restored database, on a real PostgreSQL.

import gleam/erlang/process
import gleam/option.{None, Some}
import people
import people/db.{fresh, provider, sign_in, with_db, word}

pub fn every_session_and_word_of_the_provider_ends_test() {
  use db <- with_db
  let store = people.postgres(db)
  let subject = fresh()
  let asked = process.new_subject()
  let provider = provider(asked, subject, fn() { Ok(word(subject)) })
  let assert Ok(people.SignedIn(person:, cookie:)) = sign_in(store, provider)
  let assert Ok(people.SignedIn(cookie: local, ..)) =
    people.sign_in_local(store)
  assert people.is_active(store, person_id: person.id) == Ok(True)

  let assert Ok(people.SignedOut(sessions:, people: unconfirmed)) =
    people.sign_everyone_out(db)
  assert sessions >= 2
  assert unconfirmed >= 1
  assert people.resume_session(store, Some(provider), cookie:)
    == Error(people.NotSignedIn)
  assert people.resume_session(store, None, cookie: local)
    == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  // The local user has no provider that could vouch again.
  assert people.is_active(store, person_id: people.local_user.id) == Ok(True)
}
