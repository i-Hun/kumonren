//// Slice: the one local user signs in. The hub has checked the token already.

import gleam/option.{None}
import gleam/result
import people/database
import people/domain.{type Person}
import people/grant_store
import people/ports
import people/secret.{type Secret}
import people/session_store

/// The first sign-in creates the local user, later ones find the same.
pub fn handle(
  store: database.Scope,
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
  // A person is locked before their sessions, also here: the reaping deletes
  // old sessions of this user, and in a transaction of the caller the writing
  // of the person comes after it.
  use _ <- result.try(
    database.together(store, grant_store.lock_person(_, issuer)),
  )
  use _ <- result.try(session_store.forget_expired_sessions(store))
  use started <- result.try(session_store.start_session(store, person, session))
  case started {
    ports.Started(person:) -> Ok(person)
    ports.Waiting | ports.ShutOut ->
      Error(ports.StoreDefect("the local user is not let in"))
  }
}
