//// Slice: the browser comes back from the provider with a code.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import people/attempt.{type Attempt}
import people/domain.{type Door, type Person}
import people/ports
import people/secret.{type Secret}

pub type Command {
  Command(
    attempt: Attempt,
    state: String,
    code: String,
    person_id: String,
    door: Door,
  )
}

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
pub fn handle(
  store: ports.Store,
  provider: ports.Provider,
  secret: Secret,
  command: Command,
) -> Result(Person, Refusal) {
  let Command(attempt:, state:, code:, person_id:, door:) = command
  use <- bool.guard(
    !secret.same(state, attempt.state(attempt)),
    Error(NotYours),
  )
  use first <- result.try(
    store.use_attempt(attempt.id(attempt)) |> result.map_error(Store),
  )
  use <- bool.guard(!first, Error(NotYours))
  use confirmed <- result.try(
    provider.exchange(code, attempt) |> result.map_error(Provider),
  )
  let ports.Confirmed(subject:, name:, refresh_token:) = confirmed
  use refresh_token <- result.try(sealed(secret, refresh_token))
  let person =
    ports.NewPerson(
      id: person_id,
      issuer: provider.issuer,
      subject:,
      name: domain.shown_name(name, subject),
      admitted: domain.enters_without_approval(door, subject),
    )
  let session = ports.NewSession(id: secret.digest(secret), refresh_token:)
  use started <- result.try(
    store.start_session(person, session) |> result.map_error(Store),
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
