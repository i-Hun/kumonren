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
    )
  let session = ports.NewSession(id: secret.digest(secret), refresh_token: None)
  use started <- result.try(store.start_session(person, session))
  option.to_result(started, ports.StoreDefect("the local user is disabled"))
}
