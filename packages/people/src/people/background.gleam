//// Work for people whose browser is away, as one record: the two decisions and
//// the grant they rest on.

import gleam/option.{type Option}
import gleam/result
import people/ask_provider/handler as ask_provider
import people/attempt.{type Attempt}
import people/keep_grant/handler as keep_grant
import people/ports
import people/refusal.{type Refusal}

/// `grant` and `refusal` are the types of the public entry.
pub type Background(grant, refusal) {
  Background(
    /// May new work begin for this person without a browser. Asks the provider
    /// unless it vouched for them in the last five minutes, so it can take as
    /// long as a request to it: never call it in a transaction. `PersonDisabled`:
    /// an administrator closed the access. `NotSignedIn`: they have to sign in
    /// once. `TryAgain`: nobody knows now. `False` is no yes either: somebody
    /// else asks the provider at this moment, so ask again in a moment.
    may_start: fn(String) -> Result(Bool, refusal),
    /// May open work go on: a turn, an approval, a tool call. Asks like
    /// `may_start`; then the word of the provider holds for ten hours. A silent
    /// provider stops nothing, a refusal takes its word away.
    may_go_on: fn(String) -> Result(Bool, refusal),
    /// What the person lets the hub do while they are away.
    grant: fn(String) -> Result(grant, refusal),
    /// `True` when a sign-in should ask for a grant: there is none, and the
    /// person did not take one back.
    wants_grant: fn(String) -> Result(Bool, refusal),
    /// The page of the provider that gives a grant without a question to the
    /// person, who has just signed in there.
    grant_url: fn(Attempt) -> Result(String, refusal),
    /// The person, the attempt, and the state and the code that their browser
    /// brought back.
    keep_grant: fn(String, Attempt, String, String) -> Result(Nil, refusal),
    /// Deletes the grant, and no sign-in asks for another one.
    withdraw_grant: fn(String) -> Result(Nil, refusal),
    /// After a withdrawal: a grant may be asked for again.
    allow_grant: fn(String) -> Result(Nil, refusal),
  )
}

pub fn background(
  store: ports.Store,
  provider: Option(ports.Provider),
  refused: fn(Refusal) -> refusal,
  told: fn(ports.Grant) -> grant,
) -> Background(grant, refusal) {
  let grants = store.grants
  Background(
    may_start: fn(person_id) {
      ask_provider.may_start(store, provider, person_id)
      |> result.map_error(fn(error) { refused(refusal.background(error)) })
    },
    may_go_on: fn(person_id) {
      ask_provider.may_go_on(store, provider, person_id)
      |> result.map_error(fn(error) { refused(refusal.background(error)) })
    },
    grant: fn(person_id) {
      grants.read(person_id) |> result.map(told) |> stored(refused)
    },
    wants_grant: fn(person_id) {
      grants.read(person_id)
      |> result.map(fn(grant) { grant == ports.Absent })
      |> stored(refused)
    },
    grant_url: fn(attempt) {
      use provider <- with_provider(provider, refused)
      provider.grant_url(attempt) |> result.map_error(refusal.provider)
    },
    keep_grant: fn(person_id, attempt, state, code) {
      use provider <- with_provider(provider, refused)
      keep_grant.Command(person_id:, attempt:, state:, code:)
      |> keep_grant.handle(store, provider, _)
      |> result.map_error(refusal.grant)
    },
    withdraw_grant: fn(person_id) {
      case grants.withdraw(person_id) {
        Ok(True) -> Ok(Nil)
        Ok(False) -> Error(refused(refusal.UnknownPerson))
        Error(error) -> Error(refused(refusal.store(error)))
      }
    },
    allow_grant: fn(person_id) { grants.allow(person_id) |> stored(refused) },
  )
}

fn stored(
  answer: Result(value, ports.StoreError),
  refused: fn(Refusal) -> refusal,
) -> Result(value, refusal) {
  result.map_error(answer, fn(error) { refused(refusal.store(error)) })
}

fn with_provider(
  provider: Option(ports.Provider),
  refused: fn(Refusal) -> refusal,
  run: fn(ports.Provider) -> Result(value, Refusal),
) -> Result(value, refusal) {
  option.to_result(provider, refusal.Failed("no provider"))
  |> result.try(run)
  |> result.map_error(refused)
}
