//// Slice: everybody who signed in at least once.

import gleam/list
import gleam/result
import people/domain.{type Person}
import people/ports

pub type Listed {
  Listed(person: Person, status: Status)
}

pub type Status {
  Active
  /// The person has to sign in first.
  MustSignIn
  Disabled
}

pub fn handle(store: ports.Store) -> Result(List(Listed), ports.StoreError) {
  use known <- result.map(store.list_people())
  list.map(known, fn(known) {
    let ports.Known(person:, disabled:, vouched:) = known
    let status = case disabled, domain.is_active(person, disabled:, vouched:) {
      True, _ -> Disabled
      False, True -> Active
      False, False -> MustSignIn
    }
    Listed(person:, status:)
  })
}
