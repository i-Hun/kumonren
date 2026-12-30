import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import people
import people/domain.{Session}
import people/ports
import people/secret
import people/test_database
import people/test_database/sql

pub fn a_session_cannot_outlive_its_provider_test() -> Nil {
  let company = domain.Person("id", "https://login.example", "ada", "Ada")
  let local = domain.Person("local", "local", "local", "Local user")
  let session = Session(company, domain.Admitted, 0, 0, 900, Some(<<1>>))
  assert domain.judge(session, company.issuer) == domain.Unconfirmed(<<1>>)
  assert domain.judge(session, "https://another.example") == domain.Over
  assert domain.judge(session, local.issuer) == domain.Over
  assert domain.judge(Session(..session, person: local), local.issuer)
    == domain.Good
  assert domain.judge(Session(..session, person: local), company.issuer)
    == domain.Over
}

pub fn an_unknown_cookie_is_nobody_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let cookie = secret.to_text(secret.new())
  assert people.resume_session(store, None, cookie:, unattended: False)
    == Error(people.NotSignedIn)
}

pub fn without_a_provider_only_the_local_user_has_sessions_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(local) = people.sign_in_local(store)
  test_database.age(database, local.cookie, 30_000.0, 0.0, 30_000.0)
  let assert Ok(visit) =
    people.resume_session(store, None, cookie: local.cookie, unattended: False)
  assert visit.person == local.person
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      panic as "unexpected refresh"
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  assert people.resume_session(store, None, cookie:, unattended: False)
    == Error(people.NotSignedIn)
  let assert Ok(row) = sql.read_row(database, test_database.digest(cookie))
  assert row.rows == []
}

pub fn a_confirmation_due_without_a_refresh_token_ends_the_session_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let base =
    test_database.provider(asked, subject, fn() { panic as "unexpected refresh" })
  let provider =
    ports.Provider(..base, exchange: fn(_, _) {
      Ok(ports.Confirmed(
        subject:,
        name: "Ada",
        verified_email: None,
        refresh_token: None,
      ))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  test_database.age(database, cookie, 1000.0, 0.0, 900.0)

  assert people.resume_session(
      store,
      Some(provider),
      cookie:,
      unattended: False,
    )
    == Error(people.NotSignedIn)
  let assert Ok(row) = sql.read_row(database, test_database.digest(cookie))
  assert row.rows == []
  assert process.receive(asked, 0) == Error(Nil)
}

pub fn a_confirmation_without_a_new_token_keeps_the_old_one_and_updates_the_name_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, subject, fn() {
      Ok(ports.Confirmed(subject, "Ada L.", None, None))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  use _ <- list.each([Nil, Nil])
  test_database.age(database, cookie, 1000.0, 0.0, 900.0)
  let assert Ok(visit) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  assert visit.person == people.Person(..person, name: "Ada L.")
  assert process.receive(asked, 0) == Ok("refresh-token")
  assert process.receive(asked, 0) == Error(Nil)
}

pub fn the_provider_confirms_every_quarter_of_an_hour_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, subject, fn() {
      Ok(ports.Confirmed(subject, "Ada L.", None, Some("refresh-2")))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  test_database.age(database, cookie, 1000.0, 0.0, 890.0)
  let assert Ok(visit) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  assert visit.person == person
  assert process.receive(asked, 0) == Error(Nil)

  use token <- list.each(["refresh-token", "refresh-2"])
  test_database.age(database, cookie, 1000.0, 0.0, 900.0)
  let assert Ok(visit) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  assert visit.person == people.Person(..person, name: "Ada L.")
  assert process.receive(asked, 0) == Ok(token)
  assert process.receive(asked, 0) == Error(Nil)
}

pub fn an_untrusted_confirmation_ends_the_session_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      Error(ports.Untrusted("sub_invalid"))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  test_database.age(database, cookie, 1000.0, 0.0, 900.0)
  assert people.resume_session(
      store,
      Some(provider),
      cookie:,
      unattended: False,
    )
    == Error(people.NotSignedIn)
  let assert Ok(row) = sql.read_row(database, test_database.digest(cookie))
  assert row.rows == []
}

pub fn a_session_that_ended_while_asking_stays_ended_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let base =
    test_database.provider(process.new_subject(), subject, fn() {
      panic as "unused refresh"
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, base)
  test_database.age(database, cookie, 1000.0, 0.0, 900.0)
  let provider =
    ports.Provider(..base, refresh: fn(_, _) {
      assert people.sign_out(store, cookie:) == Ok(Nil)
      Ok(test_database.word(subject))
    })
  assert people.resume_session(
      store,
      Some(provider),
      cookie:,
      unattended: False,
    )
    == Error(people.NotSignedIn)
  assert people.session_holds(store, Some(provider), cookie:) == Ok(False)
}

pub fn no_answer_of_the_database_gives_no_access_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  let cookie = secret.to_text(secret.new())
  assert people.resume_session(store, None, cookie:, unattended: False)
    == Error(people.TryAgain("database"))
}
