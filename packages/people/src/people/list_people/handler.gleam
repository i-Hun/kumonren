//// Slice: everybody who signed in or asked to come in.

import gleam/list
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import people/domain.{type Person}
import people/ports

pub type Listed {
  Listed(person: Person, status: Status, created_at: Timestamp)
}

pub type Status {
  /// No administrator has let them in yet.
  Waiting
  Active
  /// The person has to sign in first.
  MustSignIn
  Disabled
}

pub fn handle(store: ports.Store) -> Result(List(Listed), ports.StoreError) {
  use known <- result.map(store.list_people())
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
