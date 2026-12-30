//// Which approval step, if any, joins the caller's transaction.

import pog.{type Connection}

pub type Store {
  Pooled(database: Connection)
  Requesting(transaction: Connection)
  Deciding(transaction: Connection)
  Reviewing(transaction: Connection, proof: String)
}

pub fn postgres(database: Connection) -> Store {
  Pooled(database)
}

pub fn requesting(transaction: Connection) -> Store {
  Requesting(transaction)
}

pub fn connection(store: Store) -> Connection {
  case store {
    Pooled(database)
    | Requesting(database)
    | Deciding(database)
    | Reviewing(database, _) -> database
  }
}
