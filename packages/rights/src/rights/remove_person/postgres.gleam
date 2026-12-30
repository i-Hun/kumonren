//// PostgreSQL adapter of the slice that removes a person.

import pog
import rights/ports
import rights/postgres as shared
import rights/removal
import storage

pub fn remove(
  database: pog.Connection,
  member: String,
  by: String,
) -> Result(Nil, ports.StoreError) {
  storage.transaction(database, on_failure: shared.store_error, run: remove_in(
    _,
    member,
    by,
  ))
}

pub const remove_in = removal.remove
