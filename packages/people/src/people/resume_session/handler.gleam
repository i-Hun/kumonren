//// Slice: who sends this request. Every request asks the database, and every 15
//// minutes one of them asks the provider.

import gleam/option.{type Option, None, Some}
import gleam/result
import people/domain.{type Person, type Session}
import people/ports
import people/secret.{type Secret}

/// Only `NotSignedIn` may send the person to the sign-in.
pub type Refusal {
  NotSignedIn
  /// The provider or the database gave no answer. The session stays.
  TryAgain(detail: String)
  Broken(detail: String)
}

/// `seen_at` is written at most once a minute.
const seen_every = 60

/// `wait` pauses while another request asks the provider; it runs at most
/// `turns` times. Without a provider only the local user has sessions. An
/// `unattended` request is one that the person did not cause: it gets the same
/// answer and does not count against the idle limit.
pub fn handle(
  store: ports.Store,
  provider: Option(ports.Provider),
  secret: Secret,
  wait: fn() -> Nil,
  turns: Int,
  unattended unattended: Bool,
) -> Result(Person, Refusal) {
  let id = secret.digest(secret)
  use found <- result.try(store.read_session(id) |> result.map_error(broken))
  use session <- result.try(option.to_result(found, NotSignedIn))
  case domain.judge(session, ports.issuer(provider)), provider {
    domain.Good, _ -> {
      use _ <- result.map(case !unattended && session.idle >= seen_every {
        True -> store.seen(id) |> result.map_error(broken)
        False -> Ok(Nil)
      })
      session.person
    }
    domain.Unconfirmed(refresh_token:), Some(provider) -> {
      use asker <- result.try(
        store.ask_provider(id) |> result.map_error(broken),
      )
      case asker {
        ports.ThisRequest ->
          ask(store, provider, secret, session, refresh_token, unattended)
        ports.AnotherRequest if turns > 0 -> {
          wait()
          let turns = turns - 1
          handle(store, Some(provider), secret, wait, turns, unattended:)
        }
        ports.AnotherRequest ->
          Error(TryAgain("another request asks the provider"))
      }
    }
    domain.Over, _ | domain.Unconfirmed(..), None -> end(store.end_session, id)
  }
}

fn ask(
  store: ports.Store,
  provider: ports.Provider,
  secret: Secret,
  session: Session,
  sealed: BitArray,
  unattended: Bool,
) -> Result(Person, Refusal) {
  let id = secret.digest(secret)
  case secret.unseal(secret, sealed) {
    Ok(token) -> refresh(store, provider, secret, session, token, unattended)
    // Written for another cookie: nothing can ask the provider with it.
    Error(secret.NotOpened) | Error(secret.NotText) ->
      end(store.end_session, id)
  }
}

fn refresh(
  store: ports.Store,
  provider: ports.Provider,
  secret: Secret,
  session: Session,
  token: String,
  unattended: Bool,
) -> Result(Person, Refusal) {
  let id = secret.digest(secret)
  case provider.refresh(token, session.person.subject) {
    Ok(ports.Confirmed(subject:, name:, refresh_token:, ..)) -> {
      let name = domain.shown_name(name, subject)
      // A provider that sends no new token lets the old one be used again.
      let token = option.unwrap(refresh_token, token)
      use sealed <- result.try(
        secret.seal(secret, token)
        |> result.replace_error(Broken("not sealed")),
      )
      use confirmation <- result.try(
        store.confirm(ports.NewSession(id, Some(sealed)), name, unattended)
        |> result.map_error(broken),
      )
      case confirmation {
        ports.Kept -> Ok(domain.Person(..session.person, name:))
        ports.SessionGone -> Error(NotSignedIn)
      }
    }
    // After an answer that cannot be trusted the token may be spent.
    Error(ports.Denied(_)) | Error(ports.Untrusted(_)) -> end(store.refuse, id)
    Error(ports.Unanswered(detail:)) -> {
      use _ <- result.try(store.stop_asking(id) |> result.map_error(broken))
      Error(TryAgain("provider: " <> detail))
    }
  }
}

fn end(
  how: fn(String) -> Result(Nil, ports.StoreError),
  id: String,
) -> Result(Person, Refusal) {
  use _ <- result.try(how(id) |> result.map_error(broken))
  Error(NotSignedIn)
}

fn broken(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain("database")
    ports.StoreDefect(detail:) -> Broken(detail)
  }
}
