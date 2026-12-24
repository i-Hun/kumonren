//// Slice: every record of a person, which is also their export.

import memory/domain
import memory/ports

pub fn handle(
  store: ports.Store,
  person: String,
) -> Result(List(domain.Record), ports.StoreError) {
  store.list_own(person)
}
