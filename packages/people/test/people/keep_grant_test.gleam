import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import people/attempt
import people/domain
import people/fake
import people/keep_grant/handler.{Command}
import people/ports
import people/provider
import people/vault

fn store(calls: fake.Calls) -> ports.Store {
  ports.Store(..fake.store(calls), read_person: fn(_) {
    Ok(Some(fake.known(fake.person, domain.Admitted, Some(0))))
  })
}

fn keep(
  store: ports.Store,
  calls: fake.Calls,
  answer: Result(ports.Confirmed, ports.ProviderError),
) -> Result(Nil, handler.Refusal) {
  let attempt = attempt.new()
  Command(fake.person.id, attempt, attempt.state(attempt), "code-1")
  |> handler.handle(store, fake.provider(calls, answer), _)
}

pub fn the_grant_is_kept_sealed_test() -> Nil {
  let calls = process.new_subject()
  let kept = process.new_subject()
  let store = store(calls)
  let grants =
    ports.Grants(..store.grants, give: fn(id, sealed) {
      process.send(kept, #(id, sealed))
      Ok(ports.GrantKept)
    })
  assert keep(
      ports.Store(..store, grants:),
      calls,
      Ok(fake.confirmed(Some("token-1"))),
    )
    == Ok(Nil)
  // The attempt is spent first, so a repeat never reaches the provider.
  assert fake.calls(calls) == ["use_attempt", "exchange code-1"]
  let assert Ok(#(id, sealed)) = process.receive(kept, 0)
  assert id == fake.person.id
  assert sealed != <<"token-1":utf8>>
  let vault = fake.provider(calls, Ok(fake.confirmed(None))).vault
  assert vault.open(vault, id, sealed) == Ok("token-1")
}

pub fn a_foreign_or_repeated_return_goes_nowhere_test() -> Nil {
  let calls = process.new_subject()
  let provider = fake.provider(calls, Ok(fake.confirmed(Some("token-1"))))
  let command = fn(state) {
    Command(fake.person.id, attempt.new(), state, "code-1")
  }
  let foreign = attempt.state(attempt.new())
  assert handler.handle(store(calls), provider, command(foreign))
    == Error(handler.NotYours)
  let used =
    ports.Store(..store(calls), use_attempt: fn(_) { Ok(ports.RepeatedReturn) })
  assert keep(used, calls, Ok(fake.confirmed(Some("token-1"))))
    == Error(handler.NotYours)
  assert fake.calls(calls) == []
}

/// Somebody else may be signed in at the provider in this browser.
pub fn the_grant_of_another_person_is_refused_test() -> Nil {
  let calls = process.new_subject()
  let other = ports.Confirmed("subject-2", "Eve", None, Some("token-1"))
  assert keep(store(calls), calls, Ok(other))
    == Error(handler.Provider(ports.Untrusted("another person")))
  let moved = domain.Person(..fake.person, issuer: "https://old.example")
  let store =
    ports.Store(..store(calls), read_person: fn(_) {
      Ok(Some(fake.known(moved, domain.Admitted, Some(0))))
    })
  assert keep(store, calls, Ok(fake.confirmed(Some("token-1"))))
    == Error(handler.Provider(ports.Untrusted("another person")))
  assert !list.contains(fake.calls(calls), "give_grant")
}

pub fn an_answer_without_a_token_is_no_grant_test() -> Nil {
  let calls = process.new_subject()
  assert keep(store(calls), calls, Ok(fake.confirmed(None)))
    == Error(handler.Provider(ports.Untrusted("no refresh token")))
}

pub fn nobody_disabled_or_withdrawn_keeps_none_test() -> Nil {
  let calls = process.new_subject()
  let answer = Ok(fake.confirmed(Some("token-1")))
  let known = fn(found) {
    ports.Store(..store(calls), read_person: fn(_) { Ok(found) })
    |> keep(calls, answer)
  }
  assert known(None) == Error(handler.UnknownPerson)
  assert known(Some(fake.known(fake.person, domain.ShutOut, None)))
    == Error(handler.Disabled)
  // Who waits for an administrator counts like somebody shut out.
  assert known(Some(fake.known(fake.person, domain.Waiting, Some(0))))
    == Error(handler.Disabled)
  assert !list.contains(fake.calls(calls), "give_grant")
  let store = store(calls)
  let grants =
    ports.Grants(..store.grants, give: fn(_, _) { Ok(ports.GrantBarred) })
  assert keep(ports.Store(..store, grants:), calls, answer)
    == Error(handler.Withdrawn)
}

pub fn no_answer_keeps_nothing_test() -> Nil {
  let calls = process.new_subject()
  let silent = ports.Unanswered("timeout")
  assert keep(store(calls), calls, Error(silent))
    == Error(handler.Provider(silent))
  let down =
    ports.Store(..store(calls), use_attempt: fn(_) {
      Error(ports.StoreUnavailable)
    })
  assert keep(down, calls, Error(silent))
    == Error(handler.Store(ports.StoreUnavailable))
}

/// A provider refuses a scope that it does not know.
pub fn offline_access_is_asked_only_where_it_exists_test() -> Nil {
  let scopes = ["openid", "profile"]
  let with = list.append(scopes, ["offline_access"])
  assert provider.grant_scopes(scopes, None) == scopes
  assert provider.grant_scopes(scopes, Some(["openid"])) == scopes
  assert provider.grant_scopes(scopes, Some(["offline_access"])) == with
  assert provider.grant_scopes(with, Some(["offline_access"])) == with
  assert provider.grant_scopes(with, None) == with
}

/// A provider that needs consent refuses a silent request, so the choice of a
/// person is not silent.
pub fn only_a_request_that_nobody_chose_is_silent_test() -> Nil {
  assert provider.grant_options([], True) == [#("prompt", "none")]
  assert provider.grant_options([], False) == []
  let params = [#("access_type", "offline"), #("prompt", "consent")]
  assert provider.grant_options(params, False) == params
  assert provider.grant_options(params, True)
    == [#("access_type", "offline"), #("prompt", "none")]
}
