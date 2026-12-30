//// Which connection the caller owns. Reads use it as passed; writes that
//// take locks distinguish a pool from an open transaction.

import pog.{type Connection}

pub type Store {
  Pool(Connection)
  Within(Connection)
}

pub fn connection(store: Store) -> Connection {
  case store {
    Pool(database) | Within(database) -> database
  }
}
