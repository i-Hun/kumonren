//// Work for people whose browser is away, as one record: the two decisions and
//// the grant they rest on.

import gleam/option.{type Option}
import gleam/result
import people/ask_provider/handler as ask_provider
import people/attempt.{type Attempt}
import people/keep_grant/handler as keep_grant
import people/ports
import people/refusal.{type Refusal}

/// `start`, `grant` and `refusal` are the types of the public entry.
pub type Background(start, grant, refusal) {
  Background(
    /// May new work begin for this person without a browser. Asks the provider
    /// unless it vouched for them in the last five minutes, so it can take as
    /// long as a request to it: never call it in a transaction. Without a grant
    /// there is nothing to ask with, and a word up to 15 minutes old is a yes too.
    /// `PersonDisabled`: an administrator closed the access or has not opened it.
    /// `NotSignedIn`: they have to sign in once. `TryAgain`: the database gave no
    /// answer.
    may_start: fn(String) -> Result(start, refusal),
    /// May open work go on: a turn, an approval, a tool call. Asks like
    /// `may_start`; then the word of the provider holds for ten hours. A silent
    /// provider stops nothing, a refusal takes its word away.
    may_go_on: fn(String) -> Result(Bool, refusal),
    /// What the person lets the hub do while they are away.
    grant: fn(String) -> Result(grant, refusal),
    /// `True` when a sign-in should ask for a grant: there is none, and the
    /// person did not take one back.
    wants_grant: fn(String) -> Result(Bool, refusal),
    /// The page of the provider that gives a grant to a person who has just signed
    /// in there. It asks them nothing, and refuses if it would have to.
    silent_grant_url: fn(Attempt) -> Result(String, refusal),
    /// The same for a person who chose it: the provider may ask for their consent.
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
  started: fn(ask_provider.Start) -> start,
  told: fn(ports.Grant) -> grant,
) -> Background(start, grant, refusal) {
  let grants = store.grants
  let grant_url = fn(attempt, silent) {
    use provider <- with_provider(provider, refused)
    provider.grant_url(attempt, silent) |> result.map_error(refusal.provider)
  }
  Background(
    may_start: fn(person_id) {
      ask_provider.may_start(store, provider, person_id)
      |> result.map(started)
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
    silent_grant_url: grant_url(_, True),
    grant_url: grant_url(_, False),
    keep_grant: fn(person_id, attempt, state, code) {
      use provider <- with_provider(provider, refused)
      keep_grant.Command(person_id:, attempt:, state:, code:)
      |> keep_grant.handle(store, provider, _)
      |> result.map_error(refusal.grant)
    },
    withdraw_grant: fn(person_id) {
      case grants.withdraw(person_id) {
        Ok(ports.GrantWithdrawn) -> Ok(Nil)
        Ok(ports.PersonNotFound) -> Error(refused(refusal.UnknownPerson))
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
