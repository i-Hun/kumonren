//// Slice: everybody who signed in or asked to come in.

import gleam/list
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import people/database
import people/domain.{type Person}
import people/ports
import people/session_store

/// Somebody who signed in or asked to, and whether they may work now.
pub type Listed {
  Listed(person: Person, status: Status, created_at: Timestamp)
}

/// Being disabled comes first: such a person may not sign in either.
pub type Status {
  /// No administrator has let them in yet.
  Waiting
  Active
  /// The person has to sign in first.
  MustSignIn
  Disabled
}

/// Checks no right: the caller does.
pub fn handle(store: database.Scope) -> Result(List(Listed), ports.StoreError) {
  use known <- result.map(session_store.list_people(store))
  list.map(known, fn(known) {
    let ports.Known(person:, standing:, vouched:, created_at:) = known
    let active = domain.is_active(person, standing:, vouched:)
    let status = case standing, active {
      domain.ShutOut, _ -> Disabled
      domain.Waiting, _ -> Waiting
      domain.Admitted, True -> Active
      domain.Admitted, False -> MustSignIn
    }
    Listed(person:, status:, created_at:)
  })
}
