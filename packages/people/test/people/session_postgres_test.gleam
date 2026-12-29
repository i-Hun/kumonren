import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import people
import people/ports
import people/secret
import people/test_database
import people/test_database/sql

pub fn one_person_keeps_one_id_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider = fn(subject) {
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  }
  let ada = test_database.fresh()
  let assert Ok(first) = test_database.sign_in(store, provider(ada))
  let assert Ok(second) = test_database.sign_in(store, provider(ada))
  assert first.person == second.person
  assert first.cookie != second.cookie
  assert string.length(first.person.id) == 32
  let assert Ok(other) =
    test_database.sign_in(store, provider(test_database.fresh()))
  assert other.person.id != first.person.id
  // The same subject of another provider is another person.
  let elsewhere =
    ports.Provider(..provider(ada), issuer: "https://other.example")
  let assert Ok(stranger) = test_database.sign_in(store, elsewhere)
  assert stranger.person.id != first.person.id
}

pub fn first_sign_ins_at_the_same_time_make_one_person_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let ids =
    list.repeat(fn() { test_database.sign_in(store, provider) }, 5)
    |> test_database.at_once
    |> list.map(fn(answer) {
      let assert Ok(signed_in) = answer
      signed_in.person.id
    })
  assert list.length(list.unique(ids)) == 1
}

pub fn a_sign_in_comes_back_once_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let id = secret.digest(secret.new())
  let answers =
    test_database.at_once(list.repeat(fn() { store.use_attempt(id) }, 5))
  assert list.count(answers, fn(answer) { answer == Ok(ports.FirstReturn) })
    == 1
  assert list.count(answers, fn(answer) { answer == Ok(ports.RepeatedReturn) })
    == 4
}

pub fn a_copy_of_the_table_opens_nothing_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      Error(ports.Unanswered("unused"))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  let assert Ok(visit) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  assert visit.person == person
  let digest = test_database.digest(cookie)
  let assert Ok(returned) = sql.read_row(database, digest)
  let assert [row] = returned.rows
  assert !string.contains(row.content, cookie)
  assert !string.contains(row.content, visit.form_key)
  assert !string.contains(row.content, "refresh-token")
  // `refresh-token` as PostgreSQL writes bytes.
  assert !string.contains(row.content, "726566726573682d746f6b656e")
  // What the table has is no cookie.
  assert people.resume_session(
      store,
      Some(provider),
      cookie: digest,
      unattended: False,
    )
    == Error(people.NotSignedIn)
}

pub fn a_session_ends_by_itself_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let resume = fn(started, seen) {
    let assert Ok(people.SignedIn(cookie:, ..)) =
      test_database.sign_in(store, provider)
    test_database.age(database, cookie, started, seen, 0.0)
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  }
  let assert Ok(_) = resume(35_000.0, 1700.0)
  assert resume(36_001.0, 0.0) == Error(people.NotSignedIn)
  assert resume(1801.0, 1801.0) == Error(people.NotSignedIn)
}

pub fn a_request_keeps_an_idle_session_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(people.SignedIn(cookie:, ..)) = people.sign_in_local(store)
  test_database.age(database, cookie, 5000.0, 1700.0, 5000.0)
  let assert Ok(_) =
    people.resume_session(store, None, cookie:, unattended: False)
  let assert Ok(Some(session)) =
    store.read_session(test_database.digest(cookie))
  assert session.idle < 60
}

/// A page that nobody watches reads the hub all the time, and still ends.
pub fn an_unattended_request_leaves_the_session_idle_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  let resume = fn() {
    people.resume_session(store, Some(provider), cookie:, unattended: True)
  }
  // Seen long ago, and then also not confirmed: neither is a sign of the person.
  use confirmed <- list.each([0.0, 1000.0])
  test_database.age(database, cookie, 5000.0, 1700.0, confirmed)
  let assert Ok(_) = resume()
  let assert Ok(Some(session)) =
    store.read_session(test_database.digest(cookie))
  assert session.idle >= 1700
  assert session.unconfirmed < 900
}

pub fn sign_out_ends_only_this_browser_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(here) = people.sign_in_local(store)
  let assert Ok(there) = people.sign_in_local(store)
  assert people.sign_out(store, cookie: here.cookie) == Ok(Nil)
  assert people.sign_out(store, cookie: here.cookie) == Ok(Nil)
  assert people.resume_session(
      store,
      None,
      cookie: here.cookie,
      unattended: False,
    )
    == Error(people.NotSignedIn)
  let assert Ok(visit) =
    people.resume_session(store, None, cookie: there.cookie, unattended: False)
  assert visit.person == people.local_user
}

pub fn a_new_sign_in_clears_sessions_that_are_over_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(old) = people.sign_in_local(store)
  test_database.age(database, old.cookie, 0.0, 1900.0, 0.0)
  let assert Ok(_) = people.sign_in_local(store)
  assert store.read_session(test_database.digest(old.cookie)) == Ok(None)
}
