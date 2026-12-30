//// PostgreSQL routes for a store. Each caller transaction replaces only its
//// own operation(s); neither replaces the pool or the settlement mode.

import gleam/option.{type Option, None, Some}
import pog.{type Connection}
import storage
import usage/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the request. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. Repeat only with the same request key: a repeat
  /// may answer `AlreadySent`, and then the outcome is unknown, so the
  /// provider is not called.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// Microdollars and requests to leave unused, read under the turn budget lock.
pub type Headroom =
  fn(Connection, String) -> Result(#(Int, Int), storage.Failure)

pub type Pool {
  MeterPool(database: Connection)
  OperatorPool(database: Connection)
}

pub type AdmissionTransaction {
  AdmissionTransaction(
    transaction: Connection,
    sender: Option(String),
    headroom: Option(Headroom),
    payer_headroom_micro: Int,
  )
}

pub opaque type Store {
  Store(
    pool: Pool,
    admission: Option(AdmissionTransaction),
    limit_transaction: Option(Connection),
  )
}

pub fn postgres(database: Connection) -> Store {
  Store(MeterPool(database), None, None)
}

pub fn by_operator(database: Connection) -> Store {
  Store(OperatorPool(database), None, None)
}

pub fn admission_in(
  store: Store,
  transaction: Connection,
  claimed: Option(#(String, Headroom)),
) -> Store {
  admission_with_headroom_in(store, transaction, claimed, 0)
}

pub fn admission_with_headroom_in(
  store: Store,
  transaction: Connection,
  claimed: Option(#(String, Headroom)),
  payer_headroom_micro: Int,
) -> Store {
  let admission = case claimed {
    Some(#(sender, headroom)) ->
      AdmissionTransaction(
        transaction,
        Some(sender),
        Some(headroom),
        payer_headroom_micro,
      )
    None -> AdmissionTransaction(transaction, None, None, payer_headroom_micro)
  }
  Store(..store, admission: Some(admission))
}

pub fn limits_in(store: Store, transaction: Connection) -> Store {
  Store(..store, limit_transaction: Some(transaction))
}

pub fn pool(store: Store) -> Pool {
  store.pool
}

pub fn database(store: Store) -> Connection {
  case store.pool {
    MeterPool(database) | OperatorPool(database) -> database
  }
}

pub fn admission(store: Store) -> Option(AdmissionTransaction) {
  store.admission
}

pub fn limit_transaction(store: Store) -> Option(Connection) {
  store.limit_transaction
}
