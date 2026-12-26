//// Access that the provider or an administrator takes away, on sessions that are
//// open.

import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import people
import people/db
import people/db/sql
import people/ports

pub fn many_requests_ask_the_provider_once_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let asked = process.new_subject()
  let provider =
    db.provider(asked, subject, fn() {
      process.sleep(200)
      Ok(ports.Confirmed(subject, "Ada", Some("refresh-2")))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) = db.sign_in(store, provider)
  db.age(db, cookie, 1000.0, 1000.0, 901.0)
  let resume = fn() {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  list.each(db.at_once(list.repeat(resume, 5)), fn(answer) {
    let assert Ok(visit) = answer
    assert visit.person == person
  })
  assert process.receive(asked, 0) == Ok("refresh-token")
  assert process.receive(asked, 0) == Error(Nil)
  // The next time it asks with the token that came last.
  db.age(db, cookie, 1000.0, 0.0, 901.0)
  let assert Ok(_) = resume()
  assert process.receive(asked, 0) == Ok("refresh-2")
}

pub fn a_refused_person_is_out_at_the_next_check_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let provider =
    db.provider(process.new_subject(), db.fresh(), fn() {
      Error(ports.Denied("invalid_grant"))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) = db.sign_in(store, provider)
  let assert Ok(other) = db.sign_in(store, provider)
  let resume = fn(cookie) {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  let assert Ok(_) = resume(cookie)
  db.age(db, cookie, 1000.0, 0.0, 900.0)
  assert resume(cookie) == Error(people.NotSignedIn)
  assert resume(cookie) == Error(people.NotSignedIn)
  // The other browser asks for itself, and until then its word holds.
  assert people.is_active(store, person_id: person.id) == Ok(True)
  let assert Ok(_) = resume(other.cookie)
  db.age(db, other.cookie, 1000.0, 0.0, 900.0)
  assert resume(other.cookie) == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  // The provider lets them in again.
  let assert Ok(_) = db.sign_in(store, provider)
  assert people.is_active(store, person_id: person.id) == Ok(True)
}

pub fn a_silent_provider_keeps_the_session_for_later_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let silent =
    db.provider(process.new_subject(), subject, fn() {
      Error(ports.Unanswered("timeout"))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) = db.sign_in(store, silent)
  db.age(db, cookie, 1000.0, 0.0, 901.0)
  assert people.resume_session(store, Some(silent), cookie:, unattended: False)
    == Error(people.TryAgain("provider: timeout"))
  let back =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(_) =
    people.resume_session(store, Some(back), cookie:, unattended: False)
  Nil
}

pub fn a_request_that_died_leaves_the_question_to_the_next_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(people.SignedIn(cookie:, ..)) = db.sign_in(store, provider)
  let digest = db.digest(cookie)
  db.age(db, cookie, 1000.0, 0.0, 901.0)
  let assert Ok(_) = sql.keep_asking(db, digest, 5.0)
  assert store.ask_provider(digest) == Ok(ports.AnotherRequest)
  let assert Ok(_) = sql.keep_asking(db, digest, 31.0)
  assert store.ask_provider(digest) == Ok(ports.ThisRequest)
}

pub fn a_disabled_person_is_out_at_once_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(people.SignedIn(cookie:, person:)) = db.sign_in(store, provider)
  let resume = fn(cookie) {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  let assert Ok(other) = db.sign_in(store, provider)
  let assert Ok(_) = resume(cookie)
  assert people.disable(store, person_id: person.id, by: audit.Installation)
    == Ok(Nil)
  assert resume(cookie) == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  assert db.sign_in(store, provider) == Error(people.PersonDisabled)
  assert people.enable(store, person_id: person.id, by: audit.Installation)
    == Ok(Nil)
  // It brings back neither a session nor the word of the provider. Nobody used
  // the other one meanwhile, so only the disabling can have ended it.
  assert resume(cookie) == Error(people.NotSignedIn)
  assert resume(other.cookie) == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  let assert Ok(again) = db.sign_in(store, provider)
  assert again.person.id == person.id
  assert people.is_active(store, person_id: person.id) == Ok(True)
}

pub fn sign_in_and_disable_at_the_same_time_leave_no_session_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(first) = db.sign_in(store, provider)
  let id = first.person.id
  let sign_in = fn() {
    case db.sign_in(store, provider) {
      Ok(signed_in) -> [signed_in.cookie]
      Error(_) -> []
    }
  }
  let disable = fn() {
    let assert Ok(Nil) =
      people.disable(store, person_id: id, by: audit.Installation)
    []
  }
  let cookies =
    db.at_once([sign_in, sign_in, disable, sign_in, sign_in]) |> list.flatten
  use cookie <- list.each(cookies)
  assert people.resume_session(
      store,
      Some(provider),
      cookie:,
      unattended: False,
    )
    == Error(people.NotSignedIn)
}

pub fn the_word_of_the_provider_grows_old_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(signed_in) = db.sign_in(store, provider)
  let id = signed_in.person.id
  let assert Ok(_) = sql.age_word(db, id, 35_990.0)
  assert people.is_active(store, person_id: id) == Ok(True)
  let assert Ok(_) = sql.age_word(db, id, 36_000.0)
  assert people.is_active(store, person_id: id) == Ok(False)
}

pub fn nobody_and_the_local_user_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  assert people.is_active(store, person_id: "nobody") == Ok(False)
  assert people.disable(store, person_id: "nobody", by: audit.Installation)
    == Error(people.UnknownPerson)
  assert people.is_active(store, person_id: people.local_user.id) == Ok(True)
  assert people.disable(
      store,
      person_id: people.local_user.id,
      by: audit.Installation,
    )
    == Error(people.LocalUser)
}
