//// The store of usage on PostgreSQL, put together from its slices.

import gleam/option.{type Option}
import pog
import usage/mark_sent/postgres as mark_sent_postgres
import usage/ports
import usage/release/postgres as release_postgres
import usage/reserve/postgres as reserve_postgres
import usage/set_budget/postgres as set_budget_postgres
import usage/set_limit/postgres as set_limit_postgres
import usage/settle/postgres as settle_postgres

/// Each step is a transaction of its own.
pub fn postgres(database: pog.Connection) -> ports.Store {
  ports.Store(
    set_budget: fn(account, period, limit_micro) {
      set_budget_postgres.set_budget(database, account, period, limit_micro)
    },
    set_limit: fn(account, period, limit_micro) {
      set_limit_postgres.set_limit(database, account, period, limit_micro)
    },
    reserve: fn(request) { reserve_postgres.reserve(database, request) },
    mark_sent: fn(request_id) {
      mark_sent_postgres.mark_sent(database, request_id)
    },
    sent_age_ms: fn(request_id) {
      mark_sent_postgres.sent_age_ms(database, request_id)
    },
    settle: fn(request_id, measured) {
      settle_postgres.settle(database, request_id, measured)
    },
    release: fn(request_id) { release_postgres.release(database, request_id) },
  )
}

/// Admission joins the caller's transaction and may defer the reserve commit's disk wait.
pub fn admission_in(
  store: ports.Store,
  transaction: pog.Connection,
  claimed: Option(#(String, reserve_postgres.Headroom)),
) -> ports.Store {
  admission_with_headroom_in(store, transaction, claimed, 0)
}

/// Each payer cap and the installation budget must have this room left after
/// the actual reservation. The room itself is not held.
pub fn admission_with_headroom_in(
  store: ports.Store,
  transaction: pog.Connection,
  claimed: Option(#(String, reserve_postgres.Headroom)),
  payer_headroom_micro: Int,
) -> ports.Store {
  let leave = option.map(claimed, fn(pair) { pair.1 })
  let sender = option.map(claimed, fn(pair) { pair.0 })
  ports.Store(
    ..store,
    reserve: reserve_postgres.reserve_in(
      transaction,
      leave,
      _,
      payer_headroom_micro:,
    ),
    mark_sent: mark_sent_postgres.mark_in(transaction, sender, _),
  )
}

/// For commands of the operator: their settlement is also in the action log.
pub fn by_operator(database: pog.Connection) -> ports.Store {
  ports.Store(..postgres(database), settle: fn(request_id, measured) {
    settle_postgres.settle_by_operator(database, request_id, measured)
  })
}
