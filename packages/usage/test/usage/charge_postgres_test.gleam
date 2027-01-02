//// The charge journal on a real PostgreSQL. The trigger must refuse every
//// change, like the audit journal.

import gleam/option.{Some}
import gleam/result
import pog
import storage
import usage
import usage/database
import usage/sql

fn refused_change(
  database: pog.Connection,
  change: fn(pog.Connection) -> Result(pog.Returned(Nil), pog.QueryError),
) -> storage.Failure {
  let assert Error(failure) =
    storage.transaction(
      database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        change(transaction)
        |> result.map(fn(_) { Nil })
        |> result.map_error(storage.failure)
      },
    )
  failure
}

pub fn the_charge_journal_is_append_only_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.settle(store, id, 120) == Ok(usage.Done)
  let refused = storage.Defect(detail: "P0001 raise_exception")
  assert refused_change(database, fn(transaction) {
      sql.change_charge(transaction, id)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.delete_charge(transaction, id)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.truncate_charges(transaction)
    })
    == refused
  // The trigger fires even when the statement touches no row of the request.
  let empty = database.fresh("r")
  assert refused_change(database, fn(transaction) {
      sql.change_charge(transaction, empty)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.delete_charge(transaction, empty)
    })
    == refused
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
}

pub fn a_free_request_holds_and_charges_nothing_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  // Also when nothing is left to spend.
  assert usage.set_budget(store, account:, period:, limit_micro: 0) == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 0, 0)
    == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.settle(store, id, 0) == Ok(usage.Done)
  assert database.budget(database, account, period)
    == Some(usage.Budget(limit_micro: 0, reserved_micro: 0, settled_micro: 0))
}
