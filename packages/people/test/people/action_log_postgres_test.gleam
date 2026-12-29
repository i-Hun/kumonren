//// Sign-in, sign-out and the blocks of the operator are in the action log.

import audit
import gleam/erlang/process
import gleam/option.{None, Some}
import people
import people/action_log
import people/test_database

fn provider(subject: String) -> people.Provider {
  test_database.provider(process.new_subject(), subject, fn() {
    Ok(test_database.word(subject))
  })
}

pub fn sign_in_and_sign_out_name_the_person_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider = provider(test_database.fresh())
  let assert Ok(signed_in) = test_database.sign_in(store, provider)
  let id = signed_in.person.id
  assert people.sign_out(store, cookie: signed_in.cookie) == Ok(Nil)
  // No session ends the second time.
  assert people.sign_out(store, cookie: signed_in.cookie) == Ok(Nil)
  assert action_log.who(database, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("sign_out", audit.Person(id), None, audit.Done),
    ]
}

pub fn a_blocked_person_and_the_operator_are_recorded_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider = provider(test_database.fresh())
  let assert Ok(signed_in) = test_database.sign_in(store, provider)
  let id = signed_in.person.id
  let disable = fn(by) { people.disable(store, person_id: id, by:) }
  let enable = fn(by) { people.enable(store, person_id: id, by:) }
  assert disable(audit.Installation) == Ok(Nil)
  // Who is shut out already is not shut out by somebody else.
  assert disable(audit.Person("eve")) == Ok(Nil)
  assert test_database.sign_in(store, provider) == Error(people.PersonDisabled)
  assert enable(audit.Person("eve")) == Ok(Nil)
  assert enable(audit.Installation) == Ok(Nil)
  assert action_log.who(database, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("person.disabled", audit.Installation, None, audit.Done),
      #("sign_in", audit.Person(id), None, audit.Denied),
      #("person.enabled", audit.Person("eve"), None, audit.Done),
    ]
}

/// Otherwise a second yes would sign out whoever has come in since.
pub fn whoever_is_let_in_again_stays_signed_in_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider = provider(test_database.fresh())
  let assert Ok(people.SignedIn(person:, cookie:)) =
    test_database.sign_in(store, provider)
  let by = audit.Person("eve")
  assert people.enable(store, person_id: person.id, by:) == Ok(Nil)
  assert people.is_active(store, person_id: person.id) == Ok(True)
  let assert Ok(_) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  assert people.enable(store, person_id: "nobody", by:)
    == Error(people.UnknownPerson)
}

pub fn a_session_that_the_hub_ends_is_recorded_once_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider = provider(test_database.fresh())
  let assert Ok(signed_in) = test_database.sign_in(store, provider)
  let id = signed_in.person.id
  // Idle for a day.
  test_database.age(database, signed_in.cookie, 86_400.0, 86_400.0, 86_400.0)
  let resume = fn() {
    people.resume_session(
      store,
      Some(provider),
      cookie: signed_in.cookie,
      unattended: False,
    )
  }
  assert resume() == Error(people.NotSignedIn)
  assert resume() == Error(people.NotSignedIn)
  assert action_log.who(database, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("session.ended", audit.Installation, None, audit.Done),
    ]
}

/// No request comes back for it: the next sign-in of anybody sweeps it away.
pub fn a_session_that_is_swept_away_is_recorded_once_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let first = provider(test_database.fresh())
  let assert Ok(signed_in) = test_database.sign_in(store, first)
  let id = signed_in.person.id
  test_database.age(database, signed_in.cookie, 86_400.0, 86_400.0, 86_400.0)
  let assert Ok(_) =
    test_database.sign_in(store, provider(test_database.fresh()))
  let assert Ok(_) =
    test_database.sign_in(store, provider(test_database.fresh()))
  assert action_log.who(database, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("session.ended", audit.Installation, None, audit.Done),
    ]
}
