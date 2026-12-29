import gleam/erlang/process
import gleam/option.{None, Some}
import people
import people/attempt
import people/domain
import people/fake
import people/ports
import people/secret
import people/sign_in_company/handler.{Command}

fn command(attempt: attempt.Attempt, state: String) -> handler.Command {
  Command(
    attempt:,
    state:,
    code: "code-1",
    person_id: "new-person",
    door: domain.Everybody,
  )
}

pub fn a_person_signs_in_test() -> Nil {
  let calls = process.new_subject()
  let attempt = attempt.new()
  let secret = secret.new()
  let kept = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), start_session: fn(person, session) {
      process.send(kept, #(person, session))
      Ok(ports.Started(fake.person))
    })
  let provider = fake.provider(calls, Ok(fake.confirmed(Some("refresh-1"))))
  assert handler.handle(
      store,
      provider,
      secret,
      command(attempt, attempt.state(attempt)),
    )
    == Ok(fake.person)
  // The attempt is spent first, so a repeat never reaches the provider.
  assert fake.calls(calls) == ["use_attempt", "exchange code-1"]
  let assert Ok(#(person, session)) = process.receive(kept, 0)
  assert person
    == ports.NewPerson(
      "new-person",
      fake.issuer,
      "subject-1",
      "Ada",
      admission: domain.Admit,
    )
  assert session.id == secret.digest(secret)
  // The database gets the refresh token only sealed.
  let assert Some(sealed) = session.refresh_token
  assert sealed != <<"refresh-1":utf8>>
  assert secret.unseal(secret, sealed) == Ok("refresh-1")
  assert secret.unseal(secret.new(), sealed) == Error(secret.NotOpened)
}

pub fn a_foreign_state_goes_nowhere_test() -> Nil {
  let calls = process.new_subject()
  let provider = fake.provider(calls, Ok(fake.confirmed(None)))
  let refused = fn(state) {
    handler.handle(
      fake.store(calls),
      provider,
      secret.new(),
      command(attempt.new(), state),
    )
  }
  assert refused(attempt.state(attempt.new())) == Error(handler.NotYours)
  assert refused("") == Error(handler.NotYours)
  assert fake.calls(calls) == []
}

pub fn a_repeated_return_does_not_reach_the_provider_test() -> Nil {
  let calls = process.new_subject()
  let attempt = attempt.new()
  let store =
    ports.Store(..fake.store(calls), use_attempt: fn(id) {
      assert id == attempt.id(attempt)
      Ok(ports.RepeatedReturn)
    })
  assert handler.handle(
      store,
      fake.provider(calls, Ok(fake.confirmed(None))),
      secret.new(),
      command(attempt, attempt.state(attempt)),
    )
    == Error(handler.NotYours)
  assert fake.calls(calls) == []
}

pub fn no_session_without_the_word_of_the_provider_test() -> Nil {
  let calls = process.new_subject()
  let attempt = attempt.new()
  let refused = fn(store, answer) {
    handler.handle(
      store,
      fake.provider(calls, answer),
      secret.new(),
      command(attempt, attempt.state(attempt)),
    )
  }
  let store = fake.store(calls)
  let denied = ports.Denied("invalid_grant")
  assert refused(store, Error(denied)) == Error(handler.Provider(denied))
  let untrusted = ports.Untrusted("missing_claim")
  assert refused(store, Error(untrusted)) == Error(handler.Provider(untrusted))
  let silent = ports.Unanswered("timeout")
  assert refused(store, Error(silent)) == Error(handler.Provider(silent))
  let down =
    ports.Store(..store, use_attempt: fn(_) { Error(ports.StoreUnavailable) })
  assert refused(down, Ok(fake.confirmed(None)))
    == Error(handler.Store(ports.StoreUnavailable))
  assert fake.calls(calls)
    == [
      "use_attempt", "exchange code-1", "use_attempt", "exchange code-1",
      "use_attempt", "exchange code-1",
    ]
}

pub fn whoever_is_not_let_in_gets_no_session_test() -> Nil {
  let calls = process.new_subject()
  let attempt = attempt.new()
  let refused = fn(answer) {
    handler.handle(
      ports.Store(..fake.store(calls), start_session: fn(_, _) { Ok(answer) }),
      fake.provider(calls, Ok(fake.confirmed(None))),
      secret.new(),
      command(attempt, attempt.state(attempt)),
    )
  }
  assert refused(ports.ShutOut) == Error(handler.Disabled)
  assert refused(ports.Waiting) == Error(handler.AwaitingApproval)
}

/// The store writes the request either way and hears whether it lets them in.
pub fn the_door_decides_who_needs_an_approval_test() -> Nil {
  let admission = fn(door) {
    let calls = process.new_subject()
    let kept = process.new_subject()
    let attempt = attempt.new()
    let store =
      ports.Store(
        ..fake.store(calls),
        start_session: fn(person: ports.NewPerson, _) {
          process.send(kept, person.admission)
          Ok(ports.Waiting)
        },
      )
    let _ =
      handler.handle(
        store,
        fake.provider(calls, Ok(fake.confirmed(None))),
        secret.new(),
        Command(..command(attempt, attempt.state(attempt)), door:),
      )
    process.receive(kept, 0)
  }
  assert admission(domain.Everybody) == Ok(domain.Admit)
  assert admission(domain.ApprovedOnly(None)) == Ok(domain.RequireApproval)
  assert admission(domain.ApprovedOnly(Some("subject-1"))) == Ok(domain.Admit)
  assert admission(domain.ApprovedOnly(Some("subject-2")))
    == Ok(domain.RequireApproval)
}

/// Only a word about the person is a refusal. The rest is about the settings or
/// the state of the provider, and a made-up word never reaches the log.
pub fn an_error_that_the_browser_brings_back_test() -> Nil {
  assert people.returned_error("access_denied")
    == people.ProviderRefused("access_denied")
  assert people.returned_error("invalid_scope")
    == people.TryAgain("provider: invalid_scope")
  assert people.returned_error("\n<script>")
    == people.TryAgain("provider: unknown_error")
}
