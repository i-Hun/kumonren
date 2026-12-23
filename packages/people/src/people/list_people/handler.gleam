//// Slice: everybody who signed in at least once.

import gleam/list
import gleam/result
import people/domain.{type Person}
import people/ports

pub type Listed {
  Listed(person: Person, disabled: Bool, active: Bool)
}

pub fn handle(store: ports.Store) -> Result(List(Listed), ports.StoreError) {
  use known <- result.map(store.list_people())
  list.map(known, fn(known) {
    let ports.Known(person:, disabled:, vouched:) = known
    Listed(
      person:,
      disabled:,
      active: domain.is_active(person, disabled:, vouched:),
    )
  })
}
