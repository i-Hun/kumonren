//// The PostgreSQL adapters of this module, as one store.

import people/database
import people/grants/postgres as grants
import people/ports
import people/store/postgres as store
import pog

pub fn postgres(database: pog.Connection) -> ports.Store {
  store.store(
    database.Own(database:),
    database,
    grants.grants(database.Own(database:), database),
  )
}

pub fn in_transaction(transaction: pog.Connection) -> ports.Store {
  let scope = database.Joined(transaction:)
  store.store(scope, transaction, grants.grants(scope, transaction))
}
