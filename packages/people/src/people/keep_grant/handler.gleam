//// Slice: the browser of a signed-in person comes back with a code for the
//// background grant. It changes nothing about their session.

import gleam/bool
import gleam/option.{None, Some}
import gleam/result
import people/attempt.{type Attempt}
import people/database
import people/domain
import people/grant_store
import people/ports
import people/secret
import people/session_store
import people/vault

pub type Command {
  Command(person_id: String, attempt: Attempt, state: String, code: String)
}

pub type Refusal {
  /// Another browser began this attempt, or it came back before.
  NotYours
  UnknownPerson
  Disabled
  /// The person took it back meanwhile.
  Withdrawn
  Provider(ports.ProviderError)
  Store(ports.StoreError)
}

/// A fresh answer from the provider, before the grant is written.
pub type Prepared {
  Prepared(person_id: String, sealed: BitArray)
}

/// The attempt is spent before the code is, as at sign-in.
pub fn prepare(
  store: database.Scope,
  provider: ports.Provider,
  command: Command,
) -> Result(Prepared, Refusal) {
  let Command(person_id:, attempt:, state:, code:) = command
  use <- bool.guard(
    !secret.same(state, attempt.state(attempt)),
    Error(NotYours),
  )
  use return <- result.try(
    session_store.use_attempt(store, attempt.id(attempt))
    |> result.map_error(Store),
  )
  use <- bool.guard(return == ports.RepeatedReturn, Error(NotYours))
  use confirmed <- result.try(
    provider.exchange(code, attempt) |> result.map_error(Provider),
  )
  use known <- result.try(
    session_store.read_person(store, person_id) |> result.map_error(Store),
  )
  use person <- result.try(case known {
    None -> Error(UnknownPerson)
    Some(ports.Known(standing: domain.ShutOut, ..))
    | Some(ports.Known(standing: domain.Waiting, ..)) -> Error(Disabled)
    Some(ports.Known(person:, standing: domain.Admitted, ..)) -> Ok(person)
  })
  // Somebody else is signed in at the provider in this browser now.
  use <- bool.guard(
    person.issuer != provider.issuer || person.subject != confirmed.subject,
    Error(Provider(ports.Untrusted("another person"))),
  )
  use token <- result.try(option.to_result(
    confirmed.refresh_token,
    Provider(ports.Untrusted("no refresh token")),
  ))
  vault.seal(provider.vault, person_id, token)
  |> result.map(Prepared(person_id, _))
  |> result.replace_error(Store(ports.StoreDefect("not sealed")))
}

pub fn keep(store: database.Scope, prepared: Prepared) -> Result(Nil, Refusal) {
  let Prepared(person_id:, sealed:) = prepared
  use given <- result.try(
    grant_store.give(store, person_id, sealed) |> result.map_error(Store),
  )
  case given {
    ports.GrantKept -> Ok(Nil)
    ports.GrantBarred -> Error(Withdrawn)
  }
}
