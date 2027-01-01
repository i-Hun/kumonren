import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import people
import people/ports
import people/secret
import people/store/sql as sessions_sql
import people/test_database
import people/test_database/sql
import pog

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
  let exchanged = process.new_subject()
  let subject = test_database.fresh()
  let provider =
    people.custom_provider(
      issuer: test_database.issuer,
      fresh_seconds: 300,
      grant_secret: test_database.grant_secret,
      sign_in_url: fn(_) { Ok(test_database.issuer) },
      grant_url: fn(_, _) { Ok(test_database.issuer) },
      exchange: fn(code, _) {
        process.send(exchanged, code)
        Ok(people.Confirmed(subject:, name: "Ada", refresh_token: None))
      },
      refresh: fn(_, _) { panic as "unexpected refresh" },
    )
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let sign_in = fn() {
    people.sign_in_company(
      store,
      provider,
      door: people.Everybody(None),
      attempt:,
      state:,
      code: "code",
      open: fn(_, start) { start(store, False) },
    )
  }
  let answers = test_database.at_once(list.repeat(sign_in, 5))
  assert list.count(answers, fn(answer) {
      answer == Error(people.AttemptRefused)
    })
    == 4
  let assert [Ok(signed_in)] =
    list.filter(answers, fn(answer) { answer != Error(people.AttemptRefused) })
  assert signed_in.person.subject == subject
  assert process.receive(exchanged, 0) == Ok("code")
  assert process.receive(exchanged, 0) == Error(Nil)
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
  let assert Ok(pog.Returned(rows: [session], ..)) =
    sessions_sql.read_session(database, digest)
  let assert Some(sealed) = session.refresh_token
  let assert Ok(key) = secret.from_text(cookie)
  assert secret.unseal(key, sealed) == Ok("refresh-token")
  assert secret.unseal(secret.new(), sealed) == Error(secret.NotOpened)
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
  let assert Ok(pog.Returned(rows: [session], ..)) =
    sessions_sql.read_session(database, test_database.digest(cookie))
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
  let assert Ok(pog.Returned(rows: [session], ..)) =
    sessions_sql.read_session(database, test_database.digest(cookie))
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
  let assert Ok(returned) =
    sql.read_row(database, test_database.digest(old.cookie))
  assert returned.rows == []
}

/// A sign-in of the local user inside a transaction of its caller, as at the
/// emergency account, while their expired session is signed out. Both lock the
/// person first, so neither is lost to a deadlock.
pub fn a_local_sign_in_and_the_end_of_an_old_session_do_not_deadlock_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(old) = people.sign_in_local(store)
  test_database.age(database, old.cookie, 10_000_000.0, 10_000_000.0, 0.0)
  let answer = process.new_subject()
  let assert Ok(Nil) =
    pog.transaction(database, fn(leaving) {
      let assert Ok(_) =
        people.lock_active(leaving, person_id: people.local_user.id)
      process.spawn(fn() {
        let signed =
          pog.transaction(database, fn(entering) {
            people.sign_in_local(people.in_transaction(entering))
          })
        process.send(answer, signed)
      })
      process.sleep(500)
      let joined = people.in_transaction(leaving)
      let assert Ok(Nil) = people.sign_out(joined, cookie: old.cookie)
      Ok(Nil)
    })
  let assert Ok(Ok(_)) = process.receive(answer, 10_000)
  Nil
}
