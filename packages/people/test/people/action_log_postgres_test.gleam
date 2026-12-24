//// Sign-in, sign-out and the blocks of the operator are in the action log.

import audit
import gleam/erlang/process
import gleam/option.{None, Some}
import people
import people/action_log
import people/db

fn provider(subject: String) -> people.Provider {
  db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
}

pub fn sign_in_and_sign_out_name_the_person_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let provider = provider(db.fresh())
  let assert Ok(signed_in) = db.sign_in(store, provider)
  let id = signed_in.person.id
  assert people.sign_out(store, cookie: signed_in.cookie) == Ok(Nil)
  // No session ends the second time.
  assert people.sign_out(store, cookie: signed_in.cookie) == Ok(Nil)
  assert action_log.who(db, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("sign_out", audit.Person(id), None, audit.Done),
    ]
}

pub fn a_blocked_person_and_the_operator_are_recorded_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let provider = provider(db.fresh())
  let assert Ok(signed_in) = db.sign_in(store, provider)
  let id = signed_in.person.id
  assert people.disable(store, person_id: id) == Ok(Nil)
  assert db.sign_in(store, provider) == Error(people.PersonDisabled)
  assert people.enable(store, person_id: id) == Ok(Nil)
  assert action_log.who(db, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("person.disabled", audit.Installation, None, audit.Done),
      #("sign_in", audit.Person(id), None, audit.Denied),
      #("person.enabled", audit.Installation, None, audit.Done),
    ]
}

pub fn a_session_that_the_hub_ends_is_recorded_once_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let provider = provider(db.fresh())
  let assert Ok(signed_in) = db.sign_in(store, provider)
  let id = signed_in.person.id
  // Idle for a day.
  db.age(db, signed_in.cookie, 86_400.0, 86_400.0, 86_400.0)
  let resume = fn() {
    people.resume_session(store, Some(provider), cookie: signed_in.cookie)
  }
  assert resume() == Error(people.NotSignedIn)
  assert resume() == Error(people.NotSignedIn)
  assert action_log.who(db, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("session.ended", audit.Installation, None, audit.Done),
    ]
}

/// No request comes back for it: the next sign-in of anybody sweeps it away.
pub fn a_session_that_is_swept_away_is_recorded_once_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let first = provider(db.fresh())
  let assert Ok(signed_in) = db.sign_in(store, first)
  let id = signed_in.person.id
  db.age(db, signed_in.cookie, 86_400.0, 86_400.0, 86_400.0)
  let assert Ok(_) = db.sign_in(store, provider(db.fresh()))
  let assert Ok(_) = db.sign_in(store, provider(db.fresh()))
  assert action_log.who(db, "person/" <> id)
    == [
      #("sign_in", audit.Person(id), None, audit.Allowed),
      #("session.ended", audit.Installation, None, audit.Done),
    ]
}
