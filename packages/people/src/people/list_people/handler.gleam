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
    let ports.Known(person:, account:, vouched:) = known
    let status = case account, domain.is_active(person, account:, vouched:) {
      domain.Disabled, _ -> Disabled
      domain.Enabled, True -> Active
      domain.Enabled, False -> MustSignIn
    }
    Listed(person:, status:)
  })
}
