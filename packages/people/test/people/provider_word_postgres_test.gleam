//// Access that the provider or an administrator takes away, on sessions that are
//// open.

import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import people
import people/ports
import people/test_database
import people/test_database/sql
import pog

pub fn many_requests_ask_the_provider_once_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, subject, fn() {
      process.sleep(200)
      Ok(ports.Confirmed(subject, "Ada", None, Some("refresh-2")))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  test_database.age(database, cookie, 1000.0, 1000.0, 901.0)
  let resume = fn() {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  list.each(test_database.at_once(list.repeat(resume, 5)), fn(answer) {
    let assert Ok(visit) = answer
    assert visit.person == person
  })
  assert process.receive(asked, 0) == Ok("refresh-token")
  assert process.receive(asked, 0) == Error(Nil)
  // The next time it asks with the token that came last.
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  let assert Ok(_) = resume()
  assert process.receive(asked, 0) == Ok("refresh-2")
}

pub fn a_refused_person_is_out_at_the_next_check_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      Error(ports.Denied("invalid_grant"))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  let assert Ok(other) = test_database.sign_in(store, provider)
  let resume = fn(cookie) {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  let assert Ok(_) = resume(cookie)
  test_database.age(database, cookie, 1000.0, 0.0, 900.0)
  assert resume(cookie) == Error(people.NotSignedIn)
  assert resume(cookie) == Error(people.NotSignedIn)
  // The other browser asks for itself, and until then its word holds.
  assert people.is_active(store, person_id: person.id) == Ok(True)
  let assert Ok(_) = resume(other.cookie)
  test_database.age(database, other.cookie, 1000.0, 0.0, 900.0)
  assert resume(other.cookie) == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  // The provider lets them in again.
  let assert Ok(_) = test_database.sign_in(store, provider)
  assert people.is_active(store, person_id: person.id) == Ok(True)
}

pub fn a_silent_provider_keeps_the_session_for_later_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let silent =
    test_database.provider(process.new_subject(), subject, fn() {
      Error(ports.Unanswered("timeout"))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, silent)
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  assert people.resume_session(store, Some(silent), cookie:, unattended: False)
    == Error(people.TryAgain("provider: timeout"))
  let back =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(_) =
    people.resume_session(store, Some(back), cookie:, unattended: False)
  Nil
}

/// The provider has put a new token in place of the old one, and the hub could
/// not write down what it said. The session is not confirmed, and it asks again
/// with the new token.
pub fn a_word_that_is_not_recorded_keeps_the_new_token_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let answers = process.new_subject()
  process.send(answers, Error(ports.Unrecorded(Some("refresh-2"))))
  process.send(answers, Error(ports.Unrecorded(None)))
  process.send(answers, Ok(test_database.word(subject)))
  let provider =
    test_database.provider(asked, subject, fn() {
      let assert Ok(answer) = process.receive(answers, 0)
      answer
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  let resume = fn() {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  assert resume() == Error(people.TryAgain("sign-in not recorded"))
  assert resume() == Error(people.TryAgain("sign-in not recorded"))
  let assert Ok(_) = resume()
  assert list.map([1, 2, 3], fn(_) { process.receive(asked, 0) })
    == [Ok("refresh-token"), Ok("refresh-2"), Ok("refresh-2")]
}

/// The answer comes so late that another request asked meanwhile and got its own
/// token. That one stays.
pub fn a_late_answer_does_not_replace_a_newer_token_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let quick =
    test_database.provider(asked, subject, fn() {
      Ok(ports.Confirmed(subject, "Ada", None, Some("newer")))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, quick)
  let resume = fn(provider) {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  let late =
    test_database.provider(process.new_subject(), subject, fn() {
      let digest = test_database.digest(cookie)
      let assert Ok(_) = sql.keep_asking(database, digest, 31.0)
      let assert Ok(_) = resume(quick)
      Error(ports.Unrecorded(Some("late")))
    })
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  assert resume(late) == Error(people.TryAgain("sign-in not recorded"))
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  let assert Ok(_) = resume(quick)
  assert process.receive(asked, 0) == Ok("refresh-token")
  assert process.receive(asked, 0) == Ok("newer")
}

pub fn a_refresh_that_never_completes_gives_waiters_try_again_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  // The in-flight request has claimed this session and won't clear its marker.
  let assert Ok(returned) =
    sql.keep_asking(database, test_database.digest(cookie), 0.0)
  assert returned.count == 1

  assert people.resume_session(
      store,
      Some(provider),
      cookie:,
      unattended: False,
    )
    == Error(people.TryAgain("another request asks the provider"))
  assert process.receive(asked, 0) == Error(Nil)
}

pub fn a_request_that_died_leaves_the_question_to_the_next_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  let digest = test_database.digest(cookie)
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  let assert Ok(_) = sql.keep_asking(database, digest, 31.0)
  let assert Ok(visit) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  assert visit.person.subject == subject
}

pub fn a_disabled_person_is_out_at_once_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  let resume = fn(cookie) {
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  let assert Ok(other) = test_database.sign_in(store, provider)
  let assert Ok(_) = resume(cookie)
  assert people.disable(store, person_id: person.id, by: audit.Installation)
    == Ok(Nil)
  assert resume(cookie) == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  assert test_database.sign_in(store, provider) == Error(people.PersonDisabled)
  assert people.enable(store, person_id: person.id, by: audit.Installation)
    == Ok(Nil)
  // It brings back neither a session nor the word of the provider. Nobody used
  // the other one meanwhile, so only the disabling can have ended it.
  assert resume(cookie) == Error(people.NotSignedIn)
  assert resume(other.cookie) == Error(people.NotSignedIn)
  assert people.is_active(store, person_id: person.id) == Ok(False)
  let assert Ok(again) = test_database.sign_in(store, provider)
  assert again.person.id == person.id
  assert people.is_active(store, person_id: person.id) == Ok(True)
}

pub fn sign_in_and_disable_at_the_same_time_leave_no_session_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(first) = test_database.sign_in(store, provider)
  let id = first.person.id
  let sign_in = fn() {
    case test_database.sign_in(store, provider) {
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
    test_database.at_once([sign_in, sign_in, disable, sign_in, sign_in])
    |> list.flatten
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
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(signed_in) = test_database.sign_in(store, provider)
  let id = signed_in.person.id
  let assert Ok(_) = sql.age_word(database, id, 35_990.0)
  assert people.is_active(store, person_id: id) == Ok(True)
  let assert Ok(_) = sql.age_word(database, id, 36_000.0)
  assert people.is_active(store, person_id: id) == Ok(False)
}

pub fn nobody_and_the_local_user_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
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

/// The person signs out while the provider answers for their session, and that
/// deletion is not visible yet. Nobody is vouched for through the session.
pub fn a_session_that_ends_meanwhile_vouches_for_nobody_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let first =
    test_database.provider(asked, subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, first)
  test_database.age(database, cookie, 1000.0, 0.0, 901.0)
  test_database.age_word(database, person.id, 40_000.0)
  let ended = process.new_subject()
  let leaving =
    test_database.provider(asked, subject, fn() {
      let deleted = process.new_subject()
      process.spawn(fn() {
        let assert Ok(Nil) =
          pog.transaction(database, fn(transaction) {
            let joined = people.in_transaction(transaction)
            let assert Ok(Nil) = people.sign_out(joined, cookie:)
            process.send(deleted, Nil)
            process.sleep(500)
            Ok(Nil)
          })
        process.send(ended, Nil)
      })
      let assert Ok(Nil) = process.receive(deleted, 5000)
      Ok(test_database.word(subject))
    })
  assert people.resume_session(store, Some(leaving), cookie:, unattended: False)
    == Error(people.NotSignedIn)
  let assert Ok(Nil) = process.receive(ended, 5000)
  assert people.is_active(store, person_id: person.id) == Ok(False)
}
