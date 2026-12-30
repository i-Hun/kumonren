import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import people/domain.{Person, Session}
import people/fake
import people/ports
import people/resume_session/handler
import people/secret.{type Secret}

fn session(secret: Secret) -> domain.Session {
  let assert Ok(sealed) = secret.seal(secret, "refresh-1")
  Session(
    person: fake.person,
    standing: domain.Admitted,
    age: 0,
    idle: 0,
    unconfirmed: 0,
    refresh_token: Some(sealed),
  )
}

/// What the request gets, and the calls that it took.
fn resume(
  secret: Secret,
  found: Option(domain.Session),
  answer: Result(ports.Confirmed, ports.ProviderError),
) -> #(Result(domain.Person, handler.Refusal), List(String)) {
  resume_with(secret, found, answer, fn(store) { store })
}

fn resume_with(
  secret: Secret,
  found: Option(domain.Session),
  answer: Result(ports.Confirmed, ports.ProviderError),
  change: fn(ports.Store) -> ports.Store,
) -> #(Result(domain.Person, handler.Refusal), List(String)) {
  let calls = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), read_session: fn(id) {
      assert id == secret.digest(secret)
      Ok(found)
    })
    |> change
  let provider = fake.provider(calls, answer)
  let wait = fn() { process.send(calls, "wait") }
  let outcome =
    handler.handle(store, Some(provider), secret, wait, 2, unattended: False)
  #(outcome, fake.calls(calls))
}

const unused = Error(ports.Unanswered("unused"))

pub fn a_fresh_session_needs_only_the_database_test() -> Nil {
  let secret = secret.new()
  let session = session(secret)
  assert resume(secret, Some(session), unused) == #(Ok(fake.person), [])
  let later =
    Session(
      ..session,
      idle: domain.idle_limit - 1,
      unconfirmed: 899,
      age: 35_999,
    )
  assert resume(secret, Some(later), unused) == #(Ok(fake.person), ["seen"])
}

pub fn a_session_that_is_over_ends_test() -> Nil {
  let secret = secret.new()
  let session = session(secret)
  let over = #(Error(handler.NotSignedIn), ["end_session"])
  let other = Person(..fake.person, issuer: "https://old.example")
  let local = domain.Person("local", "local", "local", "Local user")
  use session <- list.each([
    Session(..session, idle: domain.idle_limit),
    Session(..session, age: domain.age_limit),
    Session(..session, standing: domain.ShutOut),
    Session(..session, standing: domain.Waiting),
    // From before the installation changed its provider.
    Session(..session, person: other),
    Session(..session, person: local),
    // Nothing to ask the provider with.
    Session(..session, unconfirmed: domain.confirm_limit, refresh_token: None),
  ])
  assert resume(secret, Some(session), unused) == over
}

pub fn an_unknown_cookie_is_nobody_test() -> Nil {
  assert resume(secret.new(), None, unused) == #(Error(handler.NotSignedIn), [])
}

pub fn without_a_provider_only_the_local_user_has_sessions_test() -> Nil {
  let calls = process.new_subject()
  let secret = secret.new()
  let local = domain.Person("local", "local", "local", "Local user")
  let resume = fn(session) {
    ports.Store(..fake.store(calls), read_session: fn(_) { Ok(Some(session)) })
    |> handler.handle(None, secret, fn() { Nil }, 0, unattended: False)
  }
  let session = session(secret)
  // A long time after the sign-in nobody asks a provider.
  assert resume(Session(..session, person: local, unconfirmed: 30_000))
    == Ok(local)
  assert resume(session) == Error(handler.NotSignedIn)
}

pub fn the_provider_confirms_every_quarter_of_an_hour_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  let kept = process.new_subject()
  let answer =
    Ok(ports.Confirmed(
      "subject-1",
      "Ada L.",
      verified_email: None,
      refresh_token: Some("refresh-2"),
    ))
  let #(outcome, calls) =
    resume_with(secret, Some(stale), answer, fn(store) {
      ports.Store(..store, confirm: fn(session, name, _) {
        process.send(kept, #(session, name))
        Ok(ports.Kept)
      })
    })
  assert outcome == Ok(Person(..fake.person, name: "Ada L."))
  assert calls == ["ask_provider", "refresh refresh-1 of subject-1"]
  let assert Ok(#(session, "Ada L.")) = process.receive(kept, 0)
  let assert Some(sealed) = session.refresh_token
  assert secret.unseal(secret, sealed) == Ok("refresh-2")
}

pub fn a_provider_without_a_new_token_keeps_the_old_one_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  let #(outcome, _) =
    resume_with(secret, Some(stale), Ok(fake.confirmed(None)), fn(store) {
      ports.Store(..store, confirm: fn(session: ports.NewSession, _, _) {
        let assert Some(sealed) = session.refresh_token
        assert secret.unseal(secret, sealed) == Ok("refresh-1")
        Ok(ports.Kept)
      })
    })
  assert outcome == Ok(fake.person)
}

/// Revoked access ends an open session.
pub fn a_person_whom_the_provider_refuses_is_out_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  let out = #(Error(handler.NotSignedIn), [
    "ask_provider", "refresh refresh-1 of subject-1", "refuse",
  ])
  assert resume(secret, Some(stale), Error(ports.Denied("invalid_grant")))
    == out
  assert resume(secret, Some(stale), Error(ports.Untrusted("sub_invalid")))
    == out
}

pub fn a_silent_provider_gives_no_access_and_ends_nothing_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  assert resume(secret, Some(stale), Error(ports.Unanswered("timeout")))
    == #(Error(handler.TryAgain("provider: timeout")), [
      "ask_provider", "refresh refresh-1 of subject-1", "stop_asking",
    ])
}

pub fn one_request_asks_and_the_others_wait_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  let busy = fn(store) {
    ports.Store(..store, ask_provider: fn(_) { Ok(ports.AnotherRequest) })
  }
  assert resume_with(secret, Some(stale), unused, busy)
    == #(Error(handler.TryAgain("another request asks the provider")), [
      "wait", "wait",
    ])
}

pub fn a_session_that_ended_meanwhile_stays_ended_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  let gone = fn(store) {
    ports.Store(..store, confirm: fn(_, _, _) { Ok(ports.SessionGone) })
  }
  let #(outcome, _) =
    resume_with(secret, Some(stale), Ok(fake.confirmed(None)), gone)
  assert outcome == Error(handler.NotSignedIn)
}

pub fn no_answer_of_the_database_gives_no_access_test() -> Nil {
  let secret = secret.new()
  let down = fn(store) {
    ports.Store(..store, read_session: fn(_) { Error(ports.StoreUnavailable) })
  }
  assert resume_with(secret, None, unused, down)
    == #(Error(handler.TryAgain("database")), [])
}

/// A request that no person caused does not keep an idle session.
pub fn an_unattended_request_does_not_count_as_seen_test() -> Nil {
  let calls = process.new_subject()
  let secret = secret.new()
  let idle = Session(..session(secret), idle: domain.idle_limit - 1)
  let store =
    ports.Store(..fake.store(calls), read_session: fn(_) { Ok(Some(idle)) })
  assert handler.handle(store, None, secret, fn() { Nil }, 0, unattended: True)
    == Error(handler.NotSignedIn)
  let local = domain.Person("local", "local", "local", "Local user")
  let store =
    ports.Store(..store, read_session: fn(_) {
      Ok(Some(Session(..idle, person: local)))
    })
  let _ = fake.calls(calls)
  assert handler.handle(store, None, secret, fn() { Nil }, 0, unattended: True)
    == Ok(local)
  assert fake.calls(calls) == []
}

pub fn an_unattended_confirmation_keeps_when_the_person_was_seen_test() -> Nil {
  let secret = secret.new()
  let stale = Session(..session(secret), unconfirmed: domain.confirm_limit)
  let kept = process.new_subject()
  let store =
    ports.Store(
      ..fake.store(process.new_subject()),
      read_session: fn(_) { Ok(Some(stale)) },
      confirm: fn(_, _, unattended) {
        process.send(kept, unattended)
        Ok(ports.Kept)
      },
    )
  let provider = fake.provider(process.new_subject(), Ok(fake.confirmed(None)))
  let resume = fn(unattended) {
    handler.handle(store, Some(provider), secret, fn() { Nil }, 0, unattended:)
  }
  assert resume(True) == Ok(fake.person)
  assert process.receive(kept, 0) == Ok(True)
  assert resume(False) == Ok(fake.person)
  assert process.receive(kept, 0) == Ok(False)
}
