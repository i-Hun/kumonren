//// Slice: the one local user signs in. The hub has checked the token already.

import gleam/option.{None}
import gleam/result
import people/domain.{type Person}
import people/ports
import people/secret.{type Secret}

/// The first sign-in creates the local user, later ones find the same.
pub fn handle(
  store: ports.Store,
  secret: Secret,
) -> Result(Person, ports.StoreError) {
  let issuer = domain.local_issuer
  let person =
    ports.NewPerson(
      id: issuer,
      issuer:,
      subject: issuer,
      name: domain.local_name,
      admission: domain.Admit,
    )
  let session = ports.NewSession(id: secret.digest(secret), refresh_token: None)
  use _ <- result.try(store.forget_expired_sessions())
  use started <- result.try(store.start_session(person, session))
  case started {
    ports.Started(person:) -> Ok(person)
    ports.Waiting | ports.ShutOut ->
      Error(ports.StoreDefect("the local user is not let in"))
  }
}
