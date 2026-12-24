import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import people/check_session/handler
import people/domain.{Session}
import people/fake
import people/ports
import people/secret

const session =
  Session(
    person: fake.person,
    standing: domain.Admitted,
    age: 0,
    idle: 0,
    unconfirmed: 0,
    refresh_token: Some(<<"sealed":utf8>>),
  )

/// The answer and the calls beside the reading of the session.
fn check(
  found: Result(Option(domain.Session), ports.StoreError),
) -> #(Result(Bool, ports.StoreError), List(String)) {
  let calls = process.new_subject()
  let secret = secret.new()
  let store =
    ports.Store(..fake.store(calls), read_session: fn(id) {
      assert id == secret.digest(secret)
      found
    })
  let provider = fake.provider(calls, Error(ports.Unanswered("unused")))
  #(handler.handle(store, Some(provider), secret), fake.calls(calls))
}

/// A look at a session is no request: it does not put off its end.
pub fn a_session_that_holds_is_only_read_test() -> Nil {
  assert check(Ok(Some(session))) == #(Ok(True), [])
  let idle = Session(..session, idle: domain.idle_limit - 1)
  assert check(Ok(Some(idle))) == #(Ok(True), [])
}

pub fn a_session_that_is_over_or_unconfirmed_does_not_hold_test() -> Nil {
  assert check(Ok(None)) == #(Ok(False), [])
  use session <- list.each([
    Session(..session, idle: domain.idle_limit),
    Session(..session, age: domain.age_limit),
    Session(..session, standing: domain.ShutOut),
    Session(..session, standing: domain.Waiting),
    Session(..session, unconfirmed: domain.confirm_limit),
  ])
  assert check(Ok(Some(session))) == #(Ok(False), [])
}

pub fn a_silent_database_says_nothing_about_the_session_test() -> Nil {
  assert check(Error(ports.StoreUnavailable))
    == #(Error(ports.StoreUnavailable), [])
}
