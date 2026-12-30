//// A registry connection with its write transaction boundary.

import pog.{type Connection}

pub type Store {
  OwnTransaction(Connection)
  CallerTransaction(Connection)
}

pub fn connection(store: Store) -> Connection {
  case store {
    OwnTransaction(connection) | CallerTransaction(connection) -> connection
  }
}
