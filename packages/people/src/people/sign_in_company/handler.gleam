//// Slice: the browser comes back from the provider with a code.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import people/attempt.{type Attempt}
import people/database
import people/domain.{type Admission, type Person}
import people/ports
import people/secret.{type Secret}
import people/session_store

/// `person_id` is used only when the person is new.
pub type Command {
  Command(attempt: Attempt, state: String, code: String, person_id: String)
}

/// A fresh answer from the provider, before a person or session is written.
pub type Prepared {
  Prepared(
    person_id: String,
    issuer: String,
    subject: String,
    name: String,
    verified_email: Option(String),
    session: ports.NewSession,
  )
}

/// Why no session was started.
pub type Refusal {
  /// Another browser began this sign-in, or it came back before.
  NotYours
  Disabled
  AwaitingApproval
  Provider(ports.ProviderError)
  Store(ports.StoreError)
}

/// The attempt is spent before the code is, so a repeated request never reaches
/// the provider.
pub fn prepare(
  store: database.Scope,
  provider: ports.Provider,
  secret: Secret,
  command: Command,
) -> Result(Prepared, Refusal) {
  let Command(attempt:, state:, code:, person_id:) = command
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
  let ports.Confirmed(subject:, name:, verified_email:, refresh_token:) =
    confirmed
  use refresh_token <- result.try(sealed(secret, refresh_token))
  // Everyone else locks a person first and their sessions second, so reap old
  // sessions before the transaction that writes this person starts.
  use _ <- result.map(
    session_store.forget_expired_sessions(store) |> result.map_error(Store),
  )
  Prepared(
    person_id:,
    issuer: provider.issuer,
    subject:,
    name: domain.shown_name(name, subject),
    verified_email:,
    session: ports.NewSession(id: secret.digest(secret), refresh_token:),
  )
}

pub fn start(
  store: database.Scope,
  prepared: Prepared,
  admission: Admission,
) -> Result(Person, Refusal) {
  let Prepared(person_id:, issuer:, subject:, name:, session:, ..) = prepared
  let person =
    ports.NewPerson(id: person_id, issuer:, subject:, name:, admission:)
  use started <- result.try(
    session_store.start_session(store, person, session)
    |> result.map_error(Store),
  )
  case started {
    ports.Started(person:) -> Ok(person)
    ports.Waiting -> Error(AwaitingApproval)
    ports.ShutOut -> Error(Disabled)
  }
}

fn sealed(
  secret: Secret,
  refresh_token: Option(String),
) -> Result(Option(BitArray), Refusal) {
  case refresh_token {
    None -> Ok(None)
    Some(token) ->
      secret.seal(secret, token)
      |> result.map(Some)
      |> result.replace_error(Store(ports.StoreDefect("not sealed")))
  }
}
