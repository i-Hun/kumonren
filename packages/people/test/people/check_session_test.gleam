import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import people
import people/domain.{Session}
import people/ports
import people/secret
import people/test_database
import people/test_database/sql

const company = domain.Person("id", "https://login.example", "ada", "Ada")

const session = Session(company, domain.Admitted, 0, 0, 0, Some(<<1>>))

pub fn exact_session_limits_are_not_extendable_test() -> Nil {
  assert domain.judge(
      Session(
        ..session,
        age: domain.age_limit - 1,
        idle: domain.idle_limit - 1,
        unconfirmed: domain.confirm_limit - 1,
      ),
      company.issuer,
    )
    == domain.Good
  use session <- list.each([
    Session(..session, idle: domain.idle_limit),
    Session(..session, age: domain.age_limit),
    Session(..session, standing: domain.ShutOut),
    Session(..session, standing: domain.Waiting),
    Session(..session, unconfirmed: domain.confirm_limit, refresh_token: None),
  ])
  assert domain.judge(session, company.issuer) == domain.Over
}

pub fn a_session_check_neither_keeps_it_alive_nor_asks_the_provider_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, test_database.fresh(), fn() {
      Error(ports.Unanswered("unused"))
    })
  let assert Ok(people.SignedIn(cookie:, ..)) =
    test_database.sign_in(store, provider)
  let id = test_database.digest(cookie)
  test_database.age(database, cookie, 2000.0, 1700.0, 0.0)
  let assert Ok(before) = sql.read_row(database, id)
  assert people.session_holds(store, Some(provider), cookie:) == Ok(True)
  let assert Ok(after) = sql.read_row(database, id)
  assert before.rows == after.rows
  test_database.age(database, cookie, 2000.0, 1700.0, 900.0)
  assert people.session_holds(store, Some(provider), cookie:) == Ok(False)
  assert process.receive(asked, 0) == Error(Nil)
  assert people.session_holds(
      store,
      Some(provider),
      cookie: secret.to_text(secret.new()),
    )
    == Ok(False)
}

pub fn a_silent_database_says_nothing_about_the_session_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  let cookie = secret.to_text(secret.new())
  assert people.session_holds(store, None, cookie:)
    == Error(people.TryAgain("database"))
  assert people.session_holds(store, None, cookie: "not a cookie") == Ok(False)
}
