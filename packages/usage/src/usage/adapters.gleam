//// The store of usage on PostgreSQL, put together from its slices.

import pog
import usage/mark_sent/postgres as mark_sent_postgres
import usage/ports
import usage/release/postgres as release_postgres
import usage/reserve/postgres as reserve_postgres
import usage/set_budget/postgres as set_budget_postgres
import usage/set_limit/postgres as set_limit_postgres
import usage/settle/postgres as settle_postgres

/// Each step is a transaction of its own.
pub fn postgres(db: pog.Connection) -> ports.Store {
  ports.Store(
    set_budget: fn(account, period, limit_micro) {
      set_budget_postgres.set_budget(db, account, period, limit_micro)
    },
    set_limit: fn(account, period, limit_micro) {
      set_limit_postgres.set_limit(db, account, period, limit_micro)
    },
    reserve: fn(request) { reserve_postgres.reserve(db, request) },
    mark_sent: fn(request_id) { mark_sent_postgres.mark_sent(db, request_id) },
    sent_age_ms: fn(request_id) {
      mark_sent_postgres.sent_age_ms(db, request_id)
    },
    settle: fn(request_id, measured) {
      settle_postgres.settle(db, request_id, measured)
    },
    release: fn(request_id) { release_postgres.release(db, request_id) },
  )
}

/// For commands of the operator: their settlement is also in the action log.
pub fn by_operator(db: pog.Connection) -> ports.Store {
  ports.Store(..postgres(db), settle: fn(request_id, measured) {
    settle_postgres.settle_by_operator(db, request_id, measured)
  })
}
