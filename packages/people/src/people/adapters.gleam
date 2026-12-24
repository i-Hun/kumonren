//// The PostgreSQL adapters of this module, as one store.

import people/database
import people/grants/postgres as grants
import people/ports
import people/store/postgres as store
import pog

pub fn postgres(db: pog.Connection) -> ports.Store {
  store.store(database.Own(db:), db, grants.grants(database.Own(db:), db))
}

pub fn in_transaction(tx: pog.Connection) -> ports.Store {
  let scope = database.Joined(tx:)
  store.store(scope, tx, grants.grants(scope, tx))
}
