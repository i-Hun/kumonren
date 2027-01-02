//// Which approval step, if any, joins the caller's transaction.

import approval_card_scope.{type Scope}
import gleam/option.{type Option, None, Some}
import pog.{type Connection}

pub type Store {
  Pooled(database: Connection)
  Requesting(transaction: Connection, card: Option(Scope))
  Deciding(transaction: Connection)
  Reviewing(transaction: Connection, proof: String)
}

pub fn postgres(database: Connection) -> Store {
  Pooled(database)
}

pub fn requesting(transaction: Connection) -> Store {
  Requesting(transaction, None)
}

pub fn requesting_for_card(transaction: Connection, card: Scope) -> Store {
  Requesting(transaction, Some(card))
}

pub fn connection(store: Store) -> Connection {
  case store {
    Pooled(database)
    | Requesting(database, _)
    | Deciding(database)
    | Reviewing(database, _) -> database
  }
}
