//// Slice: who sends this request. Every request asks the database, and every 15
//// minutes one of them asks the provider.

import gleam/option.{type Option, None, Some}
import gleam/result
import people/database
import people/domain.{type Person, type Session}
import people/ports
import people/resume_session/polling
import people/secret.{type Secret}
import people/session_store

/// Only `NotSignedIn` may send the person to the sign-in.
pub type Refusal {
  NotSignedIn
  /// The provider or the database gave no answer. The session stays.
  TryAgain(detail: String)
  Broken(detail: String)
}

/// `seen_at` is written at most once a minute.
const seen_every = 60

/// While another request asks the provider, this polls for its answer up to
/// the wait budget. Without a provider only the local user has sessions. An
/// `unattended` request is one that the person did not cause: it gets the same
/// answer and does not count against the idle limit.
pub fn handle(
  store: database.Scope,
  provider: Option(ports.Provider),
  secret: Secret,
  unattended unattended: Bool,
) -> Result(Person, Refusal) {
  resume(store, provider, secret, domain.waits, unattended)
}

fn resume(
  store: database.Scope,
  provider: Option(ports.Provider),
  secret: Secret,
  turns: Int,
  unattended: Bool,
) -> Result(Person, Refusal) {
  let id = secret.digest(secret)
  use found <- result.try(
    session_store.read_session(store, id) |> result.map_error(broken),
  )
  use session <- result.try(option.to_result(found, NotSignedIn))
  use provider <- result.try(
    ports.vouching(provider, session.person.issuer) |> result.map_error(broken),
  )
  case domain.judge(session, ports.issuer(provider)), provider {
    domain.Good, _ -> {
      use _ <- result.map(case !unattended && session.idle >= seen_every {
        True -> session_store.seen(store, id) |> result.map_error(broken)
        False -> Ok(Nil)
      })
      session.person
    }
    domain.Unconfirmed(refresh_token:), Some(provider) -> {
      use asker <- result.try(
        session_store.ask_provider(store, id) |> result.map_error(broken),
      )
      case asker {
        ports.ThisRequest ->
          ask(store, provider, secret, session, refresh_token, unattended)
        ports.AnotherRequest if turns > 0 -> {
          polling.pause()
          resume(store, Some(provider), secret, turns - 1, unattended)
        }
        ports.AnotherRequest ->
          Error(TryAgain("another request asks the provider"))
      }
    }
    domain.Over, _ | domain.Unconfirmed(..), None ->
      ended(session_store.end_session(store, id))
  }
}

fn ask(
  store: database.Scope,
  provider: ports.Provider,
  secret: Secret,
  session: Session,
  sealed: BitArray,
  unattended: Bool,
) -> Result(Person, Refusal) {
  let id = secret.digest(secret)
  case secret.unseal(secret, sealed) {
    Ok(token) ->
      refresh(store, provider, secret, session, sealed, token, unattended)
    // Written for another cookie: nothing can ask the provider with it.
    Error(secret.NotOpened) | Error(secret.NotText) ->
      ended(session_store.end_session(store, id))
  }
}

fn refresh(
  store: database.Scope,
  provider: ports.Provider,
  secret: Secret,
  session: Session,
  asked: BitArray,
  token: String,
  unattended: Bool,
) -> Result(Person, Refusal) {
  let id = secret.digest(secret)
  // A provider that sends no new token lets the old one be used again.
  let renewed = fn(new_token) {
    secret.seal(secret, option.unwrap(new_token, token))
    |> result.replace_error(Broken("not sealed"))
  }
  case provider.refresh(token, session.person.subject) {
    Ok(ports.Confirmed(subject:, name:, refresh_token:, ..)) -> {
      let name = domain.shown_name(name, subject)
      use sealed <- result.try(renewed(refresh_token))
      use confirmation <- result.try(
        session_store.confirm(
          store,
          ports.NewSession(id, Some(sealed)),
          name,
          unattended,
        )
        |> result.map_error(broken),
      )
      case confirmation {
        ports.Kept -> Ok(domain.Person(..session.person, name:))
        ports.SessionGone -> Error(NotSignedIn)
      }
    }
    // After an answer that cannot be trusted the token may be spent.
    Error(ports.Denied(_)) | Error(ports.Untrusted(_)) ->
      ended(session_store.refuse(store, id))
    Error(ports.Unanswered(detail:)) -> {
      use _ <- result.try(
        session_store.stop_asking(store, id, asked, None)
        |> result.map_error(broken),
      )
      Error(TryAgain("provider: " <> detail))
    }
    Error(ports.Unrecorded(refresh_token:)) -> {
      use sealed <- result.try(renewed(refresh_token))
      use _ <- result.try(
        session_store.stop_asking(store, id, asked, Some(sealed))
        |> result.map_error(broken),
      )
      Error(TryAgain(ports.unrecorded))
    }
  }
}

fn ended(answer: Result(Nil, ports.StoreError)) -> Result(Person, Refusal) {
  use _ <- result.try(answer |> result.map_error(broken))
  Error(NotSignedIn)
}

fn broken(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain("database")
    ports.StoreDefect(detail:) -> Broken(detail)
  }
}
