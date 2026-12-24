//// Slice: everybody who signed in or asked to come in.

import gleam/list
import gleam/result
import people/domain.{type Person, type Standing}
import people/ports

pub type Listed {
  Listed(person: Person, standing: Standing, active: Bool)
}

pub fn handle(store: ports.Store) -> Result(List(Listed), ports.StoreError) {
  use known <- result.map(store.list_people())
  list.map(known, fn(known) {
    let ports.Known(person:, standing:, vouched:) = known
    Listed(
      person:,
      standing:,
      active: domain.is_active(person, standing:, vouched:),
    )
  })
}
