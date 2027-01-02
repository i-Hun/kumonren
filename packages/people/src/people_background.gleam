//// Work for people whose browser is away, and the grant it rests on.

import gleam/option.{type Option, None, Some}
import gleam/result
import people
import people/ask_provider/handler as ask_provider
import people/grant_store
import people/keep_grant/handler as keep_grant
import people/ports
import people/vault

/// May new work begin. Asks the provider unless its word is still fresh, so
/// never call this in a transaction. Without a grant, a browser's word holds
/// for up to 15 minutes.
pub fn may_start(
  store: people.Store,
  provider: Option(people.Provider),
  person_id: String,
) -> Result(people.Start, people.Refusal) {
  ask_provider.may_start(store, provider, person_id)
  |> result.map(fn(start) {
    case start {
      ask_provider.MayStart -> people.MayStart
      ask_provider.AskAgain -> people.AskAgain
      ask_provider.NoAnswer(detail:) -> people.NoAnswer(detail:)
    }
  })
  |> result.map_error(asking_refused)
}

/// May open work go on. Asks like `may_start`; the provider's word holds for
/// ten hours. Silence stops nothing, but a refusal takes the word away.
pub fn may_go_on(
  store: people.Store,
  provider: Option(people.Provider),
  person_id: String,
) -> Result(Bool, people.Refusal) {
  ask_provider.may_go_on(store, provider, person_id)
  |> result.map_error(asking_refused)
}

/// What the person lets the hub do while they are away, as it is kept.
pub fn grant(
  store: people.Store,
  person_id: String,
) -> Result(people.Grant, people.Refusal) {
  usable_grant(store, None, person_id)
}

/// The grant as the person sees it: one that the secret of the hub does not open
/// is absent, so that they can give a new one. The row stays. Without a provider
/// there is no secret to try, and the grant is as it is kept.
pub fn usable_grant(
  store: people.Store,
  provider: Option(people.Provider),
  person_id: String,
) -> Result(people.Grant, people.Refusal) {
  grant_store.read(store, person_id)
  |> result.map(fn(grant) {
    case grant, provider {
      ports.Given(sealed), Some(provider) ->
        case vault.open(provider.vault, person_id, sealed) {
          Ok(_) -> people.Given
          Error(_) -> people.Absent
        }
      ports.Given(_), None -> people.Given
      ports.Withdrawn, _ -> people.Withdrawn
      ports.Absent, _ -> people.Absent
    }
  })
  |> result.map_error(store_refused)
}

/// Asks for a grant if the person has none that the hub can use: only a new grant
/// gets the hub asking again. Never after the person took it back.
pub fn wants_grant(
  store: people.Store,
  provider: Option(people.Provider),
  person_id: String,
) -> Result(Bool, people.Refusal) {
  usable_grant(store, provider, person_id)
  |> result.map(fn(grant) { grant == people.Absent })
}

/// The provider's page for granting access. A silent request refuses if the
/// provider would have to ask the person; an explicit request allows consent.
pub fn grant_url(
  provider: Option(people.Provider),
  attempt: people.Attempt,
  silent silent: Bool,
) -> Result(String, people.Refusal) {
  use provider <- result.try(required_provider(provider))
  provider.grant_url(attempt, silent) |> result.map_error(provider_refused)
}

/// Writes a grant in the supplied store.
pub type KeepGrant =
  fn(people.Store) -> Result(Nil, people.Refusal)

/// The person, their attempt, and the state and code their browser brought back.
/// `keeping` runs after the provider has answered and decides whether the grant
/// is still written.
pub fn keep_grant(
  store: people.Store,
  provider: Option(people.Provider),
  person_id: String,
  attempt: people.Attempt,
  state: String,
  code: String,
  keeping keeping: fn(KeepGrant) -> Result(Nil, people.Refusal),
) -> Result(Nil, people.Refusal) {
  use provider <- result.try(required_provider(provider))
  use prepared <- result.try(
    keep_grant.prepare(
      store,
      provider,
      keep_grant.Command(person_id:, attempt:, state:, code:),
    )
    |> result.map_error(keeping_refused),
  )
  use store <- keeping
  keep_grant.keep(store, prepared) |> result.map_error(keeping_refused)
}

/// Deletes the grant, and no sign-in asks for another one.
pub fn withdraw_grant(
  store: people.Store,
  person_id: String,
) -> Result(Nil, people.Refusal) {
  case grant_store.withdraw(store, person_id) {
    Ok(ports.GrantWithdrawn) -> Ok(Nil)
    Ok(ports.PersonNotFound) -> Error(people.UnknownPerson)
    Error(error) -> Error(store_refused(error))
  }
}

/// After a withdrawal, a grant may be asked for again.
pub fn allow_grant(
  store: people.Store,
  person_id: String,
) -> Result(Nil, people.Refusal) {
  grant_store.allow(store, person_id) |> result.map_error(store_refused)
}

fn required_provider(
  provider: Option(people.Provider),
) -> Result(people.Provider, people.Refusal) {
  option.to_result(provider, people.Failed("no provider"))
}

fn asking_refused(error: ask_provider.Refusal) -> people.Refusal {
  case error {
    ask_provider.Disabled -> people.PersonDisabled
    ask_provider.NotSignedIn -> people.NotSignedIn
    ask_provider.Store(error) -> store_refused(error)
  }
}

fn keeping_refused(error: keep_grant.Refusal) -> people.Refusal {
  case error {
    keep_grant.NotYours | keep_grant.Withdrawn -> people.AttemptRefused
    keep_grant.UnknownPerson -> people.UnknownPerson
    keep_grant.Disabled -> people.PersonDisabled
    keep_grant.Provider(error) -> provider_refused(error)
    keep_grant.Store(error) -> store_refused(error)
  }
}

fn provider_refused(error: ports.ProviderError) -> people.Refusal {
  case error {
    ports.Denied(detail:) | ports.Untrusted(detail:) ->
      people.ProviderRefused(detail:)
    ports.Unanswered(detail:) -> people.TryAgain("provider: " <> detail)
    ports.Unrecorded(_) -> people.TryAgain(ports.unrecorded)
  }
}

fn store_refused(error: ports.StoreError) -> people.Refusal {
  case error {
    ports.StoreUnavailable -> people.TryAgain("database")
    ports.StoreDefect(detail:) -> people.Failed(detail:)
  }
}
