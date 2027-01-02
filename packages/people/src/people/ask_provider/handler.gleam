//// Slice: the word of the provider about a person whose browser is away.
//// The hub asks with a refresh token of its own, before new work and
//// while old work goes on. Two decisions stand on the answer: new work needs a
//// clear yes, and work that has begun stops only at a clear no.

import gleam/option.{type Option, None, Some}
import gleam/result
import people/ask_provider/postgres
import people/domain
import people/ports
import people/secret
import people/vault

pub type Refusal {
  /// An administrator closed the access, or never opened it.
  Disabled
  /// Nothing says that the provider still knows this person, and only they can
  /// change that.
  NotSignedIn
  /// The database gave no answer. It says nothing about the provider.
  Store(ports.StoreError)
}

pub type Start {
  MayStart
  /// Somebody else asks the provider at this moment, so the answer comes soon.
  AskAgain
  /// The provider is silent.
  NoAnswer(detail: String)
}

pub type Asked {
  /// The word is fresh, or no question can be asked.
  NothingToAsk
  /// The person gave no grant, or it is lost.
  WithoutGrant
  Answered
  /// Somebody else asks at this moment.
  Busy
  Silent(detail: String)
}

/// May new work begin. Only `MayStart` is a yes.
pub fn may_start(
  store: postgres.Scope,
  provider: Option(ports.Provider),
  person_id: String,
) -> Result(Start, Refusal) {
  let limit = fresh_limit(provider)
  use #(known, asked) <- result.try(ask(store, provider, person_id, limit))
  after_asking(known, limit, asked)
}

/// Decides from the latest word, even if another caller originally had the turn.
pub fn after_asking(
  known: Option(ports.Known),
  fresh_seconds: Int,
  asked: Asked,
) -> Result(Start, Refusal) {
  case known {
    None -> Error(NotSignedIn)
    Some(ports.Known(standing: domain.ShutOut, ..))
    | Some(ports.Known(standing: domain.Waiting, ..)) -> Error(Disabled)
    Some(ports.Known(person:, standing: domain.Admitted, vouched:, ..)) -> {
      let fresh = is_fresh(vouched, fresh_seconds)
      case vouched, asked {
        _, _ if person.issuer == domain.local_issuer -> Ok(MayStart)
        _, _ if fresh -> Ok(MayStart)
        _, Busy -> Ok(AskAgain)
        _, Silent(detail:) -> Ok(NoAnswer(detail:))
        // A browser is open, or was a moment ago: its session asks.
        Some(age), WithoutGrant if age < domain.confirm_limit -> Ok(MayStart)
        _, WithoutGrant | _, Answered | _, NothingToAsk -> Error(NotSignedIn)
      }
    }
  }
}

/// May open work go on. A provider that is silent does not stop it; one that
/// refuses does, because that took its word away.
pub fn may_go_on(
  store: postgres.Scope,
  provider: Option(ports.Provider),
  person_id: String,
) -> Result(Bool, Refusal) {
  use #(known, _) <- result.map(ask(
    store,
    provider,
    person_id,
    fresh_limit(provider),
  ))
  case known {
    Some(ports.Known(person:, standing:, vouched:, ..)) ->
      domain.is_active(person, standing:, vouched:)
    None -> False
  }
}

/// The person as they are after the question, if there was one.
fn ask(
  store: postgres.Scope,
  provider: Option(ports.Provider),
  person_id: String,
  fresh_seconds: Int,
) -> Result(#(Option(ports.Known), Asked), Refusal) {
  let read = fn() {
    postgres.read_person(store, person_id) |> result.map_error(Store)
  }
  use known <- result.try(read())
  case known {
    Some(ports.Known(person:, standing: domain.Admitted, vouched:, ..)) ->
      case
        is_fresh(vouched, fresh_seconds) || person.issuer == domain.local_issuer
      {
        True -> Ok(#(known, NothingToAsk))
        False -> {
          use asked <- result.try(with_grant(store, provider, person))
          case asked {
            NothingToAsk | WithoutGrant -> Ok(#(known, asked))
            // Whoever had the turn may have got an answer meanwhile.
            Answered | Busy | Silent(_) -> {
              use known <- result.map(read())
              #(known, asked)
            }
          }
        }
      }
    Some(ports.Known(standing: domain.ShutOut, ..))
    | Some(ports.Known(standing: domain.Waiting, ..))
    | None -> Ok(#(known, NothingToAsk))
  }
}

fn fresh_limit(provider: Option(ports.Provider)) -> Int {
  case provider {
    Some(provider) -> provider.fresh_seconds
    None -> domain.fresh_limit
  }
}

fn is_fresh(vouched: Option(Int), fresh_seconds: Int) -> Bool {
  case vouched {
    Some(age) -> age < fresh_seconds
    None -> False
  }
}

fn with_grant(
  store: postgres.Scope,
  provider: Option(ports.Provider),
  person: domain.Person,
) -> Result(Asked, Refusal) {
  use grant <- result.try(
    postgres.read_grant(store, person.id) |> result.map_error(Store),
  )
  use provider <- result.try(
    ports.vouching(provider, person.issuer) |> result.map_error(Store),
  )
  case grant, provider {
    ports.Absent, _ | ports.Withdrawn, _ -> Ok(WithoutGrant)
    ports.Given(_), Some(provider) if provider.issuer == person.issuer -> {
      use turn <- result.try(
        postgres.take_turn(store, person.id, provider.fresh_seconds)
        |> result.map_error(Store),
      )
      case turn {
        ports.Taken(sealed:) -> open(store, provider, person, sealed)
        ports.Busy -> Ok(Busy)
        ports.Paused -> Ok(Silent("no answer a moment ago"))
      }
    }
    // Nobody here vouches for them any more.
    ports.Given(_), _ -> Ok(NothingToAsk)
  }
}

fn open(
  store: postgres.Scope,
  provider: ports.Provider,
  person: domain.Person,
  sealed: BitArray,
) -> Result(Asked, Refusal) {
  case vault.open(provider.vault, person.id, sealed) {
    Ok(token) -> refresh(store, provider, person, sealed, token)
    // The hub runs with another secret. The grant stays for the right one, or
    // until the person signs in again.
    Error(secret.NotOpened) | Error(secret.NotText) ->
      postgres.release(store, person.id, sealed)
      |> result.replace(WithoutGrant)
      |> result.map_error(Store)
  }
}

fn refresh(
  store: postgres.Scope,
  provider: ports.Provider,
  person: domain.Person,
  sealed: BitArray,
  token: String,
) -> Result(Asked, Refusal) {
  // A provider that sends no new token lets the old one be used again.
  let renewed = fn(new_token) {
    vault.seal(provider.vault, person.id, option.unwrap(new_token, token))
    |> result.replace_error(Store(ports.StoreDefect("not sealed")))
  }
  case provider.refresh(token, person.subject) {
    Ok(ports.Confirmed(refresh_token:, ..)) -> {
      use renewed <- result.try(renewed(refresh_token))
      postgres.renew(store, person.id, sealed, renewed)
      |> result.replace(Answered)
      |> result.map_error(Store)
    }
    Error(ports.Unrecorded(refresh_token:)) -> {
      use renewed <- result.try(renewed(refresh_token))
      postgres.keep_token(store, person.id, sealed, renewed)
      |> result.replace(Silent(ports.unrecorded))
      |> result.map_error(Store)
    }
    // After an answer that cannot be trusted the token may be spent.
    Error(ports.Denied(_)) | Error(ports.Untrusted(_)) ->
      postgres.refuse(store, person.id, sealed)
      |> result.replace(Answered)
      |> result.map_error(Store)
    Error(ports.Unanswered(detail:)) ->
      postgres.silent(store, person.id)
      |> result.replace(Silent(detail))
      |> result.map_error(Store)
  }
}
